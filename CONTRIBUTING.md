# Contributing

Thank you for helping. You don't have to write code: a clear bug report or a better translation helps a lot.

## Report a problem

Open an issue and write what you said or typed, what you expected, what happened, and your macOS version. **Remove names, messages, keys and anything private from texts and screenshots first**: issues are public.

## Improve a translation

The translations were made by Claude Code (Claude Opus 5.6) and may be inaccurate, so corrections are very welcome.

Each language has its own file in `Sources/KinetikaCore/Languages`: an English line, and under it the translation. Words for stopping, confirming and dangerous buttons are in `Words.swift` there. They decide when Kinetika asks first, so please be careful with them.

## Change the code

```sh
./test.sh      # all tests, no internet or AI account needed
./build.sh     # makes build/Kinetika.app
```

- Everything the model proposes must go through the checks in `KinetikaCore/Risk.swift` and `Consent.swift`. Changes there need a test.
- A new text in the app needs a translation in every language file; the tests tell you what is missing.
- Never add real names, keys or screenshots of real windows. Tests use invented content.
- Please write comments in English.
