# Glose

An iPhone app (iOS 26) for people who read in French. Say "Que veut dire hameçon ?", or spell the word, and read the definition.

## Install on your iPhone

1. Get the dictionary (next section), if `Glose/Resources/dictionary.sqlite` does not exist.
2. Make `Config/Local.xcconfig` with one line: `DEVELOPMENT_TEAM = YOURTEAMID`.
3. Connect the iPhone. On the iPhone, turn on Settings > Privacy & Security > Developer Mode.
4. Open `Glose.xcodeproj`. Select your iPhone. Press Cmd-R.
5. If iOS blocks the app, trust the certificate in Settings > General > VPN & Device Management.

With a free Apple account, the app stops after 7 days. Press Cmd-R again to renew it.

The first use of the microphone downloads Apple's French speech model. This needs a network connection.

## Build the dictionary

The file is about 300 MB, so it is not in git. The download is about 460 MB. The unpacked data needs 4 GB.

    mkdir -p scratch
    curl -L -o scratch/fr.jsonl.gz "https://kaikki.org/frwiktionary/Fran%C3%A7ais/kaikki.org-dictionary-Fran%C3%A7ais.jsonl.gz"
    curl -L -o scratch/en.jsonl.gz "https://kaikki.org/dictionary/French/kaikki.org-dictionary-French.jsonl.gz"
    gunzip scratch/*.gz
    python3 tools/build_dictionary.py scratch/fr.jsonl scratch/en.jsonl Glose/Resources/dictionary.sqlite

## Use

- **Mic button**: tap, speak, stop. The app detects the end of your speech.
- **Lecture**: the mic stays on until you stop it. The app answers only questions such as "Que veut dire…".
- **Context**: "Que veut dire hameçon dans la phrase il a mordu à l'hameçon".
- **Spelling**: "Ça s'écrit H, A, M, E, C, O, N". You do not need to say the accents.
- **End word**: say "cherche" after the last letter to search at once. Without it, the app waits 3.5 seconds after a letter.
- **Correction**: edit the text field, then press Search.
- **Action Button**: Settings > Action Button > Controls (or Shortcut) > Que veut dire…
- **Lock Screen**: edit the Lock Screen, then replace one of the two bottom controls.
- **Livres**: add a book on the first screen. On a word, tap "Ajouter" to put it in the current book. Open the book to see its words.
- **Reflexive verbs**: ask for any form, such as "se tirer", "se débine" or "s'en est tiré". The app opens the reflexive verb. "Voir aussi" links "tirer" and "se tirer".
- **Traduire**: type a sentence in French or English. Apple translates it on the iPhone. The first use downloads the languages.
- **Traduire, by voice**: tap the mic and speak. A pause of 2.5 seconds ends the text. The mic uses the language on the left. Tap the arrows to change it.
- **Verbes pronominaux**: below a translation from French, the app shows the dictionary meaning of each reflexive verb.

## Code

| Path | Contents |
|---|---|
| `GloseKit/` | Speech parser, dictionary lookup and vocabulary. No UI. |
| `Glose/` | SwiftUI app, microphone and speech engine |
| `GloseWidget/`, `Shared/` | Lock Screen / Control Center control |
| `tools/build_dictionary.py` | Dictionary builder |

Run the tests: `cd GloseKit && swift test`. The dictionary tests are skipped if the dictionary does not exist.

In a debug build, the launch argument `-query "hameçon"` opens an entry, and `-listen YES` starts a reading session.

## Data licence

Definitions come from Wiktionnaire and Wiktionary, through kaikki.org, under CC BY-SA 4.0.
