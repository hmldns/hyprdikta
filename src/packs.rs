//! Only a catalog entry can select a model file. IPC clients send language codes.
use serde::{Deserialize, Serialize};
use std::{collections::BTreeMap, path::Path};

#[derive(Deserialize)]
struct Pack {
    id: String,
    languages: BTreeMap<String, String>,
}

#[derive(Clone, Serialize)]
pub struct Language {
    pub value: String,
    label: String,
    #[serde(skip)]
    pub pack: String,
}

pub fn installed(folder: &Path) -> Vec<Language> {
    available(|id| folder.join(format!("{id}.tzf")).is_file())
}

fn available(present: impl Fn(&str) -> bool) -> Vec<Language> {
    let packs: Vec<Pack> = serde_json::from_str(include_str!("packs.json")).expect("pack catalog");
    let mut choices = BTreeMap::new();
    for pack in packs.into_iter().filter(|p| present(&p.id)) {
        for (value, label) in pack.languages {
            // The first installed entry wins for overlapping models.
            choices.entry(value.clone()).or_insert_with(|| Language {
                value,
                label,
                pack: pack.id.clone(),
            });
        }
    }
    let mut options: Vec<_> = choices.into_values().collect();
    options.sort_by(|a, b| a.label.cmp(&b.label));
    options
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn languages_follow_installed_files() {
        let base = available(|id| id == "en-ru-uk");
        assert_eq!(
            base.iter().map(|l| l.value.as_str()).collect::<Vec<_>>(),
            ["en", "ru", "uk"]
        );
        let all = available(|_| true);
        assert_eq!(all.len(), 94);
        for (code, pack) in [
            ("de", "fr-de"),
            ("zh-Hant", "zh"),
            ("bn", "bn"),
            ("fa", "fa"),
            ("en", "en-ru-uk"),
        ] {
            assert_eq!(all.iter().find(|l| l.value == code).unwrap().pack, pack);
        }
        assert_eq!(available(|id| id == "en-fa")[0].value, "fa");
        assert!(available(|id| id == "../invalid").is_empty());
    }
}
