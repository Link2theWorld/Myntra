//! `com.canonical.dbusmenu`: the rows, for whoever draws them.

use std::collections::HashMap;
use std::sync::LazyLock;

use zbus::message::{Body, Header};
use zbus::{Connection, Variant};

use super::super::rules::{Modifier, Row, doubled, keys_of};
use super::Stall;
use crate::api::tray::TrayRowKind;

pub const PATH: &str = "/MenuBar";
pub const INTERFACE: &str = "com.canonical.dbusmenu";
const ROOT: i32 = 0;

type Properties = HashMap<&'static str, Variant<'static>>;
/// A row, with those below it as many levels down as were asked for.
type Node = (i32, Properties, Vec<Variant<'static>>);

/// GNOME leaves out the keys that a row has as a property.
static SHOWS_KEYS: LazyLock<bool> = LazyLock::new(|| {
    let desktop = std::env::var("XDG_CURRENT_DESKTOP").unwrap_or_default();
    !desktop.split(':').any(|name| name == "GNOME")
});

pub fn knows(member: &str) -> bool {
    matches!(
        member,
        "GetLayout"
            | "GetGroupProperties"
            | "GetProperty"
            | "Event"
            | "EventGroup"
            | "AboutToShow"
            | "AboutToShowGroup"
    )
}

pub fn properties() -> Properties {
    Properties::from([
        ("Version", 3u32.into()),
        ("TextDirection", "ltr".into()),
        ("Status", "normal".into()),
        ("IconThemePath", Vec::<String>::new().into()),
    ])
}

pub async fn answer(
    stall: &Stall,
    connection: &Connection,
    body: &Body,
    header: &Header<'_>,
    member: &str,
) -> zbus::Result<()> {
    let (rows, revision) = {
        let exhibit = stall.exhibit();
        let rows = exhibit.look.as_ref().map(|look| look.rows.clone());
        (rows.unwrap_or_default(), exhibit.revision)
    };
    match member {
        "GetLayout" => {
            let (parent, depth, names): (i32, i32, Vec<String>) = body.deserialize()?;
            match layout(&rows, parent, depth, &names) {
                Some(node) => connection.reply(header, &(revision, node)).await,
                None => Err(zbus::Error::Failure(format!("no row {parent}"))),
            }
        }
        "GetGroupProperties" => {
            let (numbers, names): (Vec<i32>, Vec<String>) = body.deserialize()?;
            let found: Vec<(i32, Properties)> = every(&rows)
                .into_iter()
                .filter(|row| numbers.is_empty() || numbers.contains(&row.number))
                .map(|row| (row.number, only(of_row(row, *SHOWS_KEYS), &names)))
                .collect();
            connection.reply(header, &found).await
        }
        "GetProperty" => {
            let (number, name): (i32, String) = body.deserialize()?;
            let value = find(&rows, number)
                .and_then(|row| of_row(row, *SHOWS_KEYS).remove(name.as_str()))
                .ok_or_else(|| zbus::Error::Failure(format!("no {name} for {number}")))?;
            connection.reply(header, &value).await
        }
        "Event" => {
            let (number, kind, _, _): (i32, String, Variant<'_>, u32) = body.deserialize()?;
            connection.reply(header, &()).await?;
            happened(stall, number, &kind);
            Ok(())
        }
        "EventGroup" => {
            let events: Vec<(i32, String, Variant<'_>, u32)> = body.deserialize()?;
            connection.reply(header, &Vec::<i32>::new()).await?;
            for (number, kind, _, _) in events {
                happened(stall, number, &kind);
            }
            Ok(())
        }
        // Every change has been announced already.
        "AboutToShow" => connection.reply(header, &false).await,
        _ => {
            let nothing = (Vec::<i32>::new(), Vec::<i32>::new());
            connection.reply(header, &nothing).await
        }
    }
}

fn happened(stall: &Stall, number: i32, kind: &str) {
    if kind == "clicked" {
        stall.desk.choose(number);
    }
}

/// Where the rows are still the same ones, an open menu can change in place.
pub async fn announce(connection: &Connection, stall: &Stall, before: &[Row]) -> zbus::Result<()> {
    let (rows, revision) = {
        let exhibit = stall.exhibit();
        let rows = exhibit.look.as_ref().map(|look| look.rows.clone());
        (rows.unwrap_or_default(), exhibit.revision)
    };
    if let Some((updated, removed)) = changes(before, &rows, *SHOWS_KEYS) {
        return emit(connection, "ItemsPropertiesUpdated", &(updated, removed)).await;
    }
    emit(connection, "LayoutUpdated", &(revision, ROOT)).await
}

async fn emit<B>(connection: &Connection, signal: &str, body: &B) -> zbus::Result<()>
where
    B: serde::Serialize + zbus::zvariant::DynamicType,
{
    connection
        .emit_signal(None::<&str>, PATH, INTERFACE, signal, body)
        .await
}

type Changes = (Vec<(i32, Properties)>, Vec<(i32, Vec<&'static str>)>);

/// Nothing when there are other rows than before, or in another order.
fn changes(before: &[Row], after: &[Row], shows_keys: bool) -> Option<Changes> {
    let (before, after) = (every(before), every(after));
    let shape = |rows: &[&Row]| -> Vec<_> {
        rows.iter()
            .map(|row| (row.number, row.kind, row.children.len()))
            .collect()
    };
    if shape(&before) != shape(&after) {
        return None;
    }
    let mut changes = Changes::default();
    for (before, after) in before.into_iter().zip(after) {
        let (before, mut now) = (of_row(before, shows_keys), of_row(after, shows_keys));
        let removed: Vec<_> = before
            .keys()
            .filter(|name| !now.contains_key(*name))
            .copied()
            .collect();
        now.retain(|name, value| before.get(name) != Some(value));
        if !now.is_empty() {
            changes.0.push((after.number, now));
        }
        if !removed.is_empty() {
            changes.1.push((after.number, removed));
        }
    }
    Some(changes)
}

fn layout(rows: &[Row], parent: i32, depth: i32, names: &[String]) -> Option<Node> {
    if parent == ROOT {
        let properties = Properties::from([("children-display", "submenu".into())]);
        return Some((ROOT, only(properties, names), below(rows, depth, names)));
    }
    find(rows, parent).map(|row| node(row, depth, names))
}

fn node(row: &Row, depth: i32, names: &[String]) -> Node {
    let properties = only(of_row(row, *SHOWS_KEYS), names);
    (row.number, properties, below(&row.children, depth, names))
}

/// A depth below zero means all of them.
fn below(rows: &[Row], depth: i32, names: &[String]) -> Vec<Variant<'static>> {
    if depth == 0 {
        return Vec::new();
    }
    rows.iter()
        .map(|row| Variant::new(node(row, depth - 1, names)))
        .collect()
}

fn only(mut properties: Properties, names: &[String]) -> Properties {
    if !names.is_empty() {
        properties.retain(|name, _| names.iter().any(|wanted| wanted == name));
    }
    properties
}

fn every(rows: &[Row]) -> Vec<&Row> {
    rows.iter()
        .flat_map(|row| std::iter::once(row).chain(every(&row.children)))
        .collect()
}

fn find(rows: &[Row], number: i32) -> Option<&Row> {
    every(rows).into_iter().find(|row| row.number == number)
}

fn of_row(row: &Row, shows_keys: bool) -> Properties {
    if row.kind == TrayRowKind::Line {
        return Properties::from([("type", "separator".into())]);
    }
    let mut label = doubled(&row.label, '_');
    let mut properties = Properties::from([("enabled", Variant::from(row.enabled))]);
    if let Some(shortcut) = &row.shortcut {
        if shows_keys {
            properties.insert("shortcut", vec![keys(shortcut)].into());
        } else {
            label = format!("{label} ({})", doubled(shortcut, '_'));
        }
    }
    properties.insert("label", label.into());
    match row.kind {
        TrayRowKind::Tick => {
            properties.insert("toggle-type", "checkmark".into());
            properties.insert("toggle-state", i32::from(row.ticked).into());
        }
        TrayRowKind::Group => {
            properties.insert("children-display", "submenu".into());
        }
        TrayRowKind::Plain | TrayRowKind::Line => {}
    }
    properties
}

fn keys(shortcut: &str) -> Vec<String> {
    let (modifiers, key) = keys_of(shortcut);
    modifiers
        .iter()
        .map(|modifier| match modifier {
            Modifier::Control => "Control",
            Modifier::Alt => "Alt",
            Modifier::Shift => "Shift",
            Modifier::Meta => "Super",
        })
        .chain([key])
        .map(str::to_owned)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::common::Runs;

    fn row(number: i32, kind: TrayRowKind, label: &str) -> Row {
        Row {
            number,
            id: number.to_string(),
            kind,
            label: label.to_owned(),
            shortcut: None,
            enabled: true,
            ticked: false,
            runs: Runs::NotifyOnly,
            children: Vec::new(),
        }
    }

    fn rows() -> Vec<Row> {
        let mut show = row(1, TrayRowKind::Plain, "a_b");
        show.shortcut = Some("Ctrl+Alt+V".to_owned());
        let mut group = row(3, TrayRowKind::Group, "more");
        group.children = vec![row(4, TrayRowKind::Tick, "global")];
        vec![show, row(2, TrayRowKind::Line, ""), group]
    }

    #[test]
    fn a_layout_has_the_form_that_every_desktop_reads() {
        let (number, properties, children) = layout(&rows(), ROOT, -1, &[]).unwrap();
        assert_eq!(number, ROOT);
        assert_eq!(properties["children-display"], "submenu".into());
        assert_eq!(children.len(), 3);
        for child in &children {
            assert_eq!(child.value_signature().to_string(), "(ia{sv}av)");
        }
        assert_eq!(layout(&rows(), ROOT, 0, &[]).unwrap().2, []);
        assert_eq!(layout(&rows(), 3, -1, &[]).unwrap().2.len(), 1);
        assert_eq!(layout(&rows(), 3, 1, &[]).unwrap().2.len(), 1);
        assert_eq!(layout(&rows(), 9, -1, &[]), None);
        let (_, properties, _) = layout(&rows(), 1, 0, &["label".to_owned()]).unwrap();
        assert_eq!(properties.keys().collect::<Vec<_>>(), [&"label"]);
    }

    #[test]
    fn a_row_says_what_it_is() {
        let rows = rows();
        let show = of_row(&rows[0], true);
        assert_eq!(show["label"], "a__b".into());
        let expected = vec![vec!["Control".to_owned(), "Alt".to_owned(), "V".to_owned()]];
        assert_eq!(show["shortcut"], expected.into());
        let show = of_row(&rows[0], false);
        assert_eq!(show["label"], "a__b (Ctrl+Alt+V)".into());
        assert!(!show.contains_key("shortcut"));
        assert_eq!(of_row(&rows[1], true)["type"], "separator".into());
        assert_eq!(of_row(&rows[2], true)["children-display"], "submenu".into());
        let tick = of_row(&rows[2].children[0], true);
        assert_eq!(tick["toggle-state"], 0i32.into());
    }

    #[test]
    fn rows_that_stay_change_in_place_and_others_make_a_new_layout() {
        let before = rows();
        let mut after = rows();
        after[0].shortcut = None;
        after[2].children[0].ticked = true;
        let (updated, removed) = changes(&before, &after, true).unwrap();
        assert_eq!(
            updated,
            [(4, Properties::from([("toggle-state", 1i32.into())]))]
        );
        assert_eq!(removed, [(1, vec!["shortcut"])]);

        after.swap(0, 1);
        assert!(changes(&before, &after, true).is_none());
        after.remove(0);
        assert!(changes(&before, &after, true).is_none());
    }
}
