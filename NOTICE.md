# Credits and third-party notices

**Mandarin Tutor** — the idea and concept: Arthur. © 2026 Arthur (art-ship-it).

The application's source code is released under the [MIT Licence](LICENSE). The licence covers the
code in this repository that Arthur owns. It does **not** replace the licences of the data below,
which keep their own terms.

## Bundled data

| Data | Source | Licence | Where |
| --- | --- | --- | --- |
| Dictionary entries | [CC-CEDICT](https://cc-cedict.org/) | CC BY-SA 4.0 | `MandarinTutor/Resources/Dictionary/` |
| Word frequency | [wordfreq](https://github.com/rspeer/wordfreq) | CC BY-SA 4.0 (data) | `MandarinTutor/Resources/Dictionary/` |
| Stroke-order graphics | [Make Me a Hanzi](https://github.com/skishore/makemeahanzi), derived from Arphic PL fonts | Arphic Public License | `MandarinTutor/Resources/StrokeOrder/` |

What the licences mean in practice:

- **CC BY-SA 4.0 (dictionary).** Anyone may use and redistribute the dictionary database, including
  commercially, if they give credit, say what changed and share their version of the database under the
  same licence. This applies to the database, not to the Swift code that reads it. Anyone who
  redistributes the app with the database must keep the credit and the same-licence terms for that data.
- **Arphic Public License (stroke data).** Redistribution is allowed if the licence text and notices are
  kept; the full text is in `MandarinTutor/Resources/StrokeOrder/ARPHICPL.TXT`.

## Services the app can talk to

These are separate services with their own terms; nothing from them is bundled.

- [OpenRouter](https://openrouter.ai): the optional AI tutor, using the learner's own key.
- [Supabase](https://supabase.com): optional account, sync and administration backend.
- Apple Speech framework: speech recognition.

## Third-party Swift code

None. The app has no third-party Swift packages.
