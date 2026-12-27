# apk-emulator-test

Installs APKs on a real Android emulator in GitHub Actions, launches each app,
and commits the screenshots back here under `shots/`. This is the "install it
and open it before we hand it over" step for the apps built for the owner.

## Run it

1. Open **Actions -> apk-emulator -> Run workflow**.
2. Leave the `targets` box empty to use `targets.txt`, or type lines of
   `label | drive-file-id-or-url` (separate several with `;`).
3. Wait for the run. Screenshots land in `shots/` in a commit made by the bot.

It also runs on its own once a day at 04:00 UTC.

## Feeding a batch

Edit `targets.txt` in the browser (pencil icon) and commit:

```
quran-8.0.8 | 1IwxHaw4N8Z1eG8cAdVYm5D54-67wdErH
cash-2.5.3  | 1QqTjuG9UkR67CrfLiQxhfD_zBMBZ7v_X
```

A Drive file id is the part of a share link between `/d/` and `/view`, or the
`id=` value. A direct `https://...apk` URL works too.

**The Drive file must be readable without signing in** ("Anyone with the link"),
because the runner has no Google login. A private file downloads as a Google
sign-in page and the run records `download failed` in `shots/<label>-error.txt`.

## What a run leaves in shots/

| file | meaning |
| --- | --- |
| `<label>.png` | the app 10s after launch |
| `<label>-2.png` | the same screen 6s later |
| `<label>-ui.xml` | the UI tree (text, buttons, ids) |
| `<label>-apk.txt` | package name and launcher activity |
| `<label>-install.txt` | `adb install` output |
| `<label>-launch.txt` | `am start` output |
| `<label>-logcat.txt` | crash / ANR lines |
| `<label>-error.txt` | download failed |

Emulator: API 30 (Android 11), x86_64, Pixel 5 profile, animations off.
Runs on the free public-repo minutes; the repo is public for that reason.
