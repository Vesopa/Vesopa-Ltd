# A second Welsh for the apps, to compare with

From #344 (2026-12-21). The apps do not read these files. Vesopa EPOS, Vesopa Go
and the back office have the Welsh of #345 (`assets/translations/cy.json` and
`vesopa_server/public/i18n/cy.json`); #344's own way of showing Welsh was not
kept, because two of them on the same screens would clash.

| File | What it is |
| --- | --- |
| `cy-checked.json` | 9,417 texts: Gemini's Welsh, after Claude's check |
| `cy-gemini.json` | Gemini's Welsh, unchanged |
| `review-2026-12-21.json` | the 1,395 corrections, each with Gemini's text and the reason |
| `glossary.md` | the words to use every time |

On 2026-12-24 the live Welsh was worded differently in 1,567 of the till's 3,112
shared texts, 832 of Vesopa Go's 1,971 and 1,624 of the back office's 3,739.
Neither has been read by a Welsh speaker.
