# TinyASR language packs

Use `make install-language CODE=fr` for a language or `make install PACKS=fr-de` for a whole pack. Both install French and German. Choose one in **Settings → Recognition language** before dictating. [Installation guide and test coverage](guide.md#language-packs)

The [TinyASR model card](https://huggingface.co/TelegramMessenger/TinyASR) describes 75 languages and script variants. The [pinned model directory](https://github.com/dkaraush/tinyasr/tree/c2e03f26442ab2e4b9e14c3919a85eede2f86d84/models) contains 38 recognition packs. Some include multiple scripts or dialects, so the number of choices in Settings differs from the language count.

Codes are case-sensitive. When two installed packs offer the same choice, hyprdikta uses the dedicated Bengali or Persian model first. English always uses the default pack. The list describes available models. Most have yet to be tested in hyprdikta.

| Pack ID | Languages and codes |
|---|---|
| `en-ru-uk` | **Default** · English (`en`), Russian (`ru`), Ukrainian (`uk`) |
| `am` | Amharic (`am`) |
| `ar` | Arabic (`ar`), Arabic (Egypt) (`ar-EG`), Arabic (Levantine) (`ar-Levantine`), Arabic (Gulf) (`ar-Gulf`), Arabic (Iraq) (`ar-IQ`), Arabic (Morocco) (`ar-MA`), Arabic (Algeria) (`ar-DZ`), Arabic (Tunisia) (`ar-TN`), Arabic (Libya) (`ar-LY`), Arabic (Sudan) (`ar-SD`), Arabic (Yemen) (`ar-YE`), Arabic (Mauritania) (`ar-MR`) |
| `be` | Belarusian (`be`) |
| `bg-sr-hr-bs-sl-mk` | Bulgarian (`bg`), Serbian (Cyrillic) (`sr`), Serbian (Latin) (`sr_latn`), Croatian (`hr`), Bosnian (`bs`), Slovenian (`sl`), Macedonian (`mk`) |
| `bn` | Bengali (`bn`) |
| `el` | Greek (`el`) |
| `en-es-it-pt` | Spanish (`es`), Italian (`it`), Portuguese (`pt`) |
| `en-km` | Khmer (`km`) |
| `fa` | Persian (`fa`) |
| `en-fa` | Persian (`fa`) |
| `fr-de` | French (`fr`), German (`de`) |
| `gu-bn-pa-si-or-as` | Gujarati (`gu`), Bengali (`bn`), Punjabi (`pa`), Sinhala (`si`), Odia (`or`), Assamese (`as`) |
| `he` | Hebrew (`he`) |
| `hi-mr-ur` | Hindi (`hi`), Hindi (Devanagari) (`hi-Deva`), Marathi (`mr`), Marathi (Devanagari) (`mr-Deva`), Urdu (`ur`) |
| `hu-fi-et` | Hungarian (`hu`), Finnish (`fi`), Estonian (`et`) |
| `id-ms` | Indonesian (`id`), Malay (`ms`) |
| `ja` | Japanese (`ja`), Japanese (Hiragana) (`ja-Hira`), Japanese (Katakana) (`ja-Kana`) |
| `ka-hy` | Georgian (`ka`), Armenian (`hy`) |
| `kk-ky` | Kazakh (`kk`), Kyrgyz (`ky`) |
| `ko` | Korean (`ko`) |
| `ku` | Kurdish (Kurmanji) (`ku-Kurmanji`), Kurdish (Sorani) (`ku-Sorani`) |
| `lt-lv` | Lithuanian (`lt`), Latvian (`lv`) |
| `mn` | Mongolian (`mn`) |
| `my` | Burmese (`my`) |
| `nl-sv-no-da-is-af` | Dutch (`nl`), Swedish (`sv`), Norwegian (Bokmål) (`no-Bokmål`), Norwegian (Nynorsk) (`no-Nynorsk`), Danish (`da`), Icelandic (`is`), Afrikaans (`af`) |
| `pl-cs-sk` | Polish (`pl`), Czech (`cs`), Slovak (`sk`) |
| `ro-sq` | Romanian (`ro`), Albanian (`sq`) |
| `ta-te-kn-ml` | Tamil (`ta`), Telugu (`te`), Kannada (`kn`), Malayalam (`ml`) |
| `tg` | Tajik (`tg`) |
| `th-lo` | Thai (`th`), Lao (`lo`) |
| `tk` | Turkmen (`tk`) |
| `tr-az` | Turkish (`tr`), Azerbaijani (`az`) |
| `tt-ba` | Tatar (`tt`), Bashkir (`ba`) |
| `uz` | Uzbek (Latin) (`uz-Latn`), Uzbek (Latin and Russian) (`uz-Latin-Russian`), Uzbek (Cyrillic) (`uz-Cyrl`) |
| `vi` | Vietnamese (`vi`) |
| `yue` | Cantonese (`yue`) |
| `zh` | Chinese (Simplified) (`zh-Hans`), Chinese (Traditional) (`zh-Hant`) |
