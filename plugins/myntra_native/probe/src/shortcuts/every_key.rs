//! Every key there is, by the tables that come with Flutter: what the interface gets
//! for a press is what it has to be pressed by later.

use std::collections::HashMap;
use std::path::PathBuf;
use std::time::Duration;

use super::{Place, USUAL, apply, heard, hotkey, listening};

fn source(name: &str) -> String {
    let root = std::env::var_os("FLUTTER_ROOT").expect("FLUTTER_ROOT is where Flutter is");
    let services = "packages/flutter/lib/src/services";
    let file = PathBuf::from(root).join(services).join(name);
    std::fs::read_to_string(&file).unwrap_or_else(|error| panic!("{}: {error}", file.display()))
}

fn number(text: &str) -> u32 {
    let digits = text.trim().trim_start_matches("0x");
    u32::from_str_radix(digits, if text.contains("0x") { 16 } else { 10 }).expect("a number")
}

pub fn all(table: &str) -> Vec<(String, Place)> {
    let keys = source("keyboard_key.g.dart");
    let usb: HashMap<_, _> = keys
        .lines()
        .filter_map(|line| {
            let (_, line) = line.split_once("static const PhysicalKeyboardKey ")?;
            let (name, line) = line.split_once(" = PhysicalKeyboardKey(")?;
            Some((name.to_owned(), number(line.split_once(')')?.0)))
        })
        .collect();
    let maps = source("keyboard_maps.g.dart");
    let (_, map) = maps.split_once(&format!(" {table} =")).expect("the table");
    let (map, _) = map.split_once("};").expect("the end of the table");
    map.lines()
        .filter_map(|line| {
            let (code, name) = line.split_once(": PhysicalKeyboardKey.")?;
            let name = name.trim_end_matches(',').to_owned();
            let usb = *usb.get(&name)?;
            let code = u16::try_from(number(code)).ok()?;
            Some((name, Place { usb, code }))
        })
        .collect()
}

/// Presses each one of them. Every one that can be had has to be heard, and nobody else
/// may have more of them than `taken`.
pub fn try_all(table: &str, at_least: usize, taken: &[&str]) {
    let mut stage = listening();
    let (mut count, mut refused, mut silent) = (0, Vec::new(), Vec::new());
    for (name, place) in all(table) {
        match apply_quietly(&mut stage, place).as_deref() {
            Some("keyNotUsable") => continue,
            Some(problem) => {
                refused.push((name, problem.to_owned()));
                continue;
            }
            None => {}
        }
        super::hold(place, USUAL, Duration::from_millis(10));
        if heard_soon(&mut stage) {
            count += 1;
        } else {
            silent.push(name);
        }
    }
    apply(&mut stage, &[]);
    println!("  {count} keys work; taken: {refused:?}; silent: {silent:?}");
    assert!(silent.is_empty());
    assert!(
        refused
            .iter()
            .all(|(name, _)| taken.contains(&name.as_str()))
    );
    assert!(count >= at_least);
}

fn apply_quietly(stage: &mut crate::stage::Stage, place: Place) -> Option<String> {
    let wanted = serde_json::json!({"wanted": [hotkey("key", place, USUAL)]});
    let results = stage.ask(&format!("shortcuts.apply {wanted}"));
    let results = results.expect("the results");
    results[0]["problem"].as_str().map(str::to_owned)
}

fn heard_soon(stage: &mut crate::stage::Stage) -> bool {
    let now = stage.ask("shortcuts.heard").expect("what it heard");
    now == serde_json::json!(["key"]) || heard(stage) == ["key"]
}
