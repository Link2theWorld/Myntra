//! The files with `[Groups]` of `key=value` that desktops keep everything in.

/// Group, key and value, in the order of the file.
pub fn keys(text: &str) -> impl Iterator<Item = (&str, &str, &str)> {
    let mut group = "";
    text.lines().filter_map(move |line| {
        let line = line.trim();
        if let Some(name) = line
            .strip_prefix('[')
            .and_then(|line| line.strip_suffix(']'))
        {
            group = name;
            return None;
        }
        let (key, value) = line.split_once('=')?;
        (!key.starts_with('#')).then(|| (group, key.trim_end(), value.trim_start()))
    })
}

/// The first of that name, and nothing when it is empty.
pub fn value<'a>(text: &'a str, group: &str, key: &str) -> Option<&'a str> {
    keys(text)
        .find(|(its_group, its_key, _)| *its_group == group && *its_key == key)
        .map(|(_, _, value)| value)
        .filter(|value| !value.is_empty())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_key_belongs_to_the_group_above_it() {
        let text = "a=0\n# b=1\n[One]\na = 1 \nb=x=y\n\n[Two]\r\na=2\r\nnothing\nc=\n";
        assert_eq!(
            keys(text).collect::<Vec<_>>(),
            [
                ("", "a", "0"),
                ("One", "a", "1"),
                ("One", "b", "x=y"),
                ("Two", "a", "2"),
                ("Two", "c", ""),
            ]
        );
        assert_eq!(value(text, "Two", "a"), Some("2"));
        assert_eq!(value(text, "Two", "b"), None);
        assert_eq!(value(text, "Two", "c"), None);
    }
}
