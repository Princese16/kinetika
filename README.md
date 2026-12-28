<p align="center"><img src="docs/images/icon.png" alt="Kinetika icon" width="112"></p>

<h1 align="center">Kinetika</h1>

<p align="center"><b>Say it. Watch it happen.</b><br>An open-source voice and screen agent for your Mac that works with the AI you choose.</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-0DA894" alt="License: MIT"></a>
  <img src="https://img.shields.io/badge/version-0.1.8%20beta-orange" alt="Version 0.1.8 beta">
  <img src="https://img.shields.io/badge/macOS-15%2B-black?logo=apple" alt="macOS 15 or later">
  <img src="https://img.shields.io/badge/Windows-planned-lightgrey" alt="Windows planned">
  <img src="https://img.shields.io/badge/Linux-planned-lightgrey" alt="Linux planned">
  <img src="https://img.shields.io/badge/languages-29-0DA894" alt="29 languages">
</p>

<p align="center">
  <img src="docs/images/demo.gif" alt="You say: write to Alex that I'll be late. Kinetika types the e-mail, asks before it presses Send, and sends it after you say: yes, send it." width="640">
</p>

<p align="center"><sub>Drawn by the app itself with invented content.</sub></p>

| [![Video: a quick tour of Kinetika](docs/images/video-tour.png)](https://cdn.jsdelivr.net/gh/Princese16/kinetika@b5ab39cef4a10eb1b216b4700352750a722af98b/docs/video/kinetika-tour.mp4) | [![Video: one errand from question to sent e-mail](docs/images/video-errand.png)](https://cdn.jsdelivr.net/gh/Princese16/kinetika@2473a55b13b8b8add473178f193116fa77efbbc6/docs/video/kinetika-errand.mp4) |
|:---:|:---:|
| **A quick tour** (24 s, with sound) | **One errand, start to finish** (28 s, with sound) |

<p align="center"><sub>Click to play. Both videos are animated previews, not screen recordings.</sub></p>

Kinetika is a small helper that lives in your menu bar. You say or type what you want, and it does it on your screen: it reads the window in front, moves its own green pointer, presses buttons and types for you. Use your ChatGPT or another subscription, an API key, or a model that runs on your own Mac.

> [!WARNING]
> **This is beta 0.1.8, tested on one Mac so far.** It can misunderstand you or press the wrong thing. Watch what it does, and don't use it where a mistake would be costly.

## Why it exists

Let's not hide the elephant in the room: Kinetika was inspired by **[Skydive](https://openai.com/index/meet-skydive/)**, the mode in OpenAI's ChatGPT app for Mac that works your computer while you talk to it. Kinetika tries to recreate that experience as closely as is possible with the tools available to everyone, and to make it accessible to more people: free, open source, and with the AI you choose.

It is not Skydive, and it does not contain any of its code. Skydive watches a live video of the screen; Kinetika mostly reads the text and buttons of the window in front, so expect it to be slower and to make more mistakes.

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 15 or later.

<p>
  <a href="https://github.com/Princese16/kinetika/releases/latest/download/Kinetika-macOS.dmg"><img src="https://img.shields.io/badge/Download-Kinetika%20for%20macOS-0DA894?style=for-the-badge&logo=apple" alt="Download Kinetika for macOS (DMG)"></a>
</p>

1. Open the file and drag Kinetika to *Applications*.
2. Open Kinetika once. macOS says it cannot check the app, because it is not signed with an Apple Developer ID yet. Close that message.
3. Go to *System Settings → Privacy & Security*, scroll down and press **Open Anyway**. You do this only once per version.

**Updating:** from version 0.1.1 on, the permissions stay when you replace Kinetika with a newer version. Coming from 0.1, macOS keeps the permission of the old version, and Kinetika tells you so. Open *System Settings → Privacy & Security → Accessibility*, select Kinetika and press **−**. Then press **Allow** in Kinetika's settings and turn it on in the list. Switching it off and on is not enough.

The only official downloads are on this repository's [releases page](https://github.com/Princese16/kinetika/releases). To check yours, compare `shasum -a 256 Kinetika-macOS.dmg` with `SHA256SUMS` there.

**The first five minutes**

1. A small arrow appears in the menu bar. In the settings, press **Allow** next to *Permission to control this Mac* and turn Kinetika on in the list that opens.
2. Press **Add AI** and connect at least one.
3. If you want to talk, download the voice model (*Setup* → *Download*, about 1.3 GB). You can also only type.
4. Press **⌥⇧ Space** (Option + Shift + Space) to turn Kinetika on or off.

Optional: *Self-check* opens a test window and tries the basics out.

### Build it yourself

Only Apple's Command Line Tools are needed (`xcode-select --install`), not Xcode.

```sh
git clone https://github.com/Princese16/kinetika.git && cd kinetika
./test.sh      # optional: run the tests
./build.sh     # makes build/Kinetika.app
```

<details>
<summary><b>Signing, and why macOS asks for the permissions again</b></summary>

`build.sh` signs the app *ad hoc*, without a certificate. That works, but macOS then sees every new build as a different app: after rebuilding you have to allow the permissions again (if a switch is already on but nothing works, remove Kinetika from the list and add it again), and the keychain may ask about the saved keys. If you have your own code signing certificate in the keychain, permissions survive rebuilding:

```sh
KINETIKA_SIGN_IDENTITY="My Certificate" ./build.sh
```

The same happens when you install a newer download: allow the permissions again.

</details>

## How it works

<p align="center"><img src="docs/images/how-it-works.png" alt="How Kinetika works: you ask, it reads the screen, your AI decides, it does the step and looks again. It asks before it presses a button that would send, post, delete, buy or pay, and you can stop it at any time." width="800"></p>

Simple requests such as *"Open Safari"* are done without any AI model. That makes them fast, and they use no tokens.

## Features

<p align="center"><img src="docs/images/hero.png" alt="Say it. Watch it happen. Kinetika circles the fastest train in a timetable and answers in one sentence." width="800"></p>

- **Works in your apps.** Opens apps and websites, presses buttons, scrolls, searches, fills in fields and spreadsheets: *"Open Safari and find a train to Boston tomorrow morning"*.
- **Writes and corrects.** *"Write to Alex that I'll be late"*, *"Fix the mistakes in this e-mail"*.
- **Shows you things.** *"Underline the mistakes"*, *"Where do I turn this on?"*, *"Trace the car in my wallpaper"*. It draws over the screen and does not change your files. The edge of a traced thing is found on your Mac.
- **Draws on a whiteboard.** With [Excalidraw](https://excalidraw.com) open: *"Draw how to bake bread in five steps"*, *"Make it bigger, I can't read the text"*, *"Tidy it up"*. It changes the board in place, and *"undo"* brings back the board as it was before your request.
- **Finds the moment in a video.** *"Find where she says how much it costs"* on YouTube, or in your own recording. It reads the transcript of the video in the background, or listens to your file on your Mac, goes to the right place and leaves the video paused there. If nothing is said, it looks at the small preview frames. It never downloads videos from YouTube. *"What is this video about?"* works the same way, without moving the video.
- **Looks at what you show it.** *"What am I holding?"*, *"And this one?"*, *"Which of the two suits me better?"* The camera turns on when you want to show something and turns off right after.
- **Remembers the screen, if you want.** *"What was the price on that page I had open?"* This is off until you turn it on. See [What leaves your Mac](#what-leaves-your-mac).
- **Does longer jobs** one step after another, and keeps notes on what it has found.
- **Remembers and repeats.** Short facts you tell it, simple rules (*"when the download finishes, open it"*) and tasks it has already learned, which it repeats without asking an AI model.
- **Speaks your language.** Listens and answers in 29 [languages](#languages).
- **Any AI.** Subscriptions, API keys, or local models with Ollama and LM Studio. See [Use the AI you already have](#use-the-ai-you-already-have).

| Shows the mistake | Shows where to press | Asks before it sends |
|---|---|---|
| ![Kinetika underlining a mistake in an e-mail](docs/images/underline.png) | ![Kinetika circling the dark mode switch](docs/images/circle.png) | ![Kinetika asking before sending](docs/images/confirm.png) |

## Platforms

| | Status |
|---|---|
| **macOS** 15 or later, Apple silicon | ✅ Available now (beta) |
| **Windows** | 🛠️ Planned |
| **Linux** | 🛠️ Planned |

Windows and Linux versions will come later. There is nothing to download for them yet, and no date. The rules and the flow of a task (`KinetikaCore`) are kept apart from the Mac-only parts, so that they can be reused.

## Use the AI you already have

<p align="center"><img src="docs/images/choose-ai.png" alt="The Add AI window: ChatGPT, Claude, Grok, GitHub Copilot and Google AI plans, API keys, models on this Mac, and your own address. The Google AI plan is marked as risky." width="720"></p>

Nothing is connected at first. Press **Add AI** in the settings:

| How | What | What it costs |
|---|---|---|
| With a subscription | ChatGPT plan (through your Codex), Claude plan (through your Claude Code), Grok (Grok Build), GitHub Copilot (Copilot CLI), Google AI (Antigravity CLI, ⚠️ **risky**, see below) | The plan you already have |
| With an API key | OpenAI, Claude, Gemini, DeepSeek, OpenRouter (one key for hundreds of models) | Paid to that service; Gemini has a free tier |
| On this Mac | Ollama, LM Studio | Free |
| Your own address | Any service that speaks the OpenAI API, such as Groq or vLLM | Depends on the service |

You can connect several. Each has a **May take over** switch, off by default: when the chosen AI reaches its limit or doesn't answer, only the ones you allowed carry on.

Under **How it thinks** you choose **One model** (the same strong model does everything: more accurate, but slower and costs more) or **Two models** (a fast one does simple jobs and a strong one helps when it gets hard: faster and cheaper).

> [!CAUTION]
> **The Google AI plan can get your access blocked.** Google's [rules](https://antigravity.google/docs/faq/) do not permit using Antigravity as a model for another app's own agent, and that is most likely what Kinetika does. Google may limit or suspend your Antigravity access, and a [reply on Google's forum](https://discuss.ai.google.dev/t/can-a-third-party-desktop-app-run-the-official-antigravity-cli-with-the-user-s-own-google-ai-pro-ultra-subscription/190447) warns about accounts too. **The safer way is Gemini with an API key.** Kinetika shows this warning and asks twice before it connects.

Read this before you connect a subscription:

<details>
<summary><b>ChatGPT plan, through your own Codex</b></summary>

If you have the official Codex or the ChatGPT app with Codex installed and signed in, Kinetika can start it and use your ChatGPT plan. OpenAI documents the interface used here ([Codex app-server](https://learn.chatgpt.com/docs/app-server)) for building it into other products, but we found no clear statement about reusing an existing Codex sign-in from another app. Your plan's limits and OpenAI's terms apply.

</details>

<details>
<summary><b>Claude plan, through your own Claude Code</b></summary>

If you have the official Claude Code installed and signed in, Kinetika can start it, unmodified, and pass your request to it. Kinetika does not sign you in, and never sees or stores your sign-in. Anthropic's [terms](https://code.claude.com/docs/en/legal-and-compliance) tell developers of other products to use API keys and do not permit them to offer Claude.ai sign-in or to route requests through users' subscriptions. We can't promise that this way of using it is allowed for your plan. If in doubt, use an API key.

</details>

<details>
<summary><b>Grok and GitHub Copilot plans, through their official programs</b></summary>

Install [Grok Build](https://docs.grok.com/build/overview) or [Copilot CLI](https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/install-copilot-cli) and sign in yourself in Terminal (`grok login` or `copilot login`). Kinetika starts the unmodified program and talks to it over the [Agent Client Protocol](https://agentclientprotocol.com). It never signs you in and never reads the sign-in. It asks the program to switch its tools off, never grants a permission, and stops the program if the model tries to use a tool. These programs may keep the conversations, including the screen text, in their own history on your Mac. Copilot's ACP support is a public preview. xAI announces using a subscription in some other apps, but we found no clear permission for every app. Your plan's limits and the service's terms apply.

</details>

<details>
<summary><b>Google AI plan, through Antigravity CLI (not recommended)</b></summary>

It works the same way as Grok and Copilot, with [Antigravity CLI](https://antigravity.google/docs/install/?tab=cli) (sign in by running `agy`). Please read the warning above first.

</details>

And about keys and local models:

<details>
<summary><b>OpenAI key</b></summary>

This is not the ChatGPT subscription: the API has its own account and is paid for separately. Get a key on the [OpenAI platform](https://platform.openai.com/api-keys).

</details>

<details>
<summary><b>Claude key</b></summary>

The clearest way to use Claude here. Create a key in the [Claude Console](https://platform.claude.com/settings/keys) and paste it into the settings. You pay Anthropic per token, separately from any Claude subscription, so set a spending limit in the Console. Kinetika's own daily limit in the settings only asks you whether to go on. Searching the web in the background costs extra, because Anthropic charges for web searches. The key is kept only in the macOS keychain and is sent only to `api.anthropic.com`. Some models require Anthropic to keep requests for 30 days, which matters if your organisation has a zero data retention agreement.

</details>

<details>
<summary><b>Gemini key</b></summary>

A key from [Google AI Studio](https://aistudio.google.com/apikey) gives more accurate, faster speech recognition, and Gemini models that can do the thinking. Please note:
- On the free tier Google may use what it receives to improve its products, and people may review it. Don't use it with anything confidential.
- Google's [terms](https://aistudio.google.com/docs/terms) say that apps offered to people in the European Economic Area, Switzerland or the United Kingdom may use only the paid services. If you are there, use a key from a project with billing turned on.
- Google requires users of the API to be 18 or older.

</details>

<details>
<summary><b>Models on this Mac: Ollama, LM Studio</b></summary>

Kinetika's instructions are long, so set the model's context length to at least 32k. Local models are usually slower and make more mistakes. Ollama's cloud models are left out of the list, because they do not run on your Mac.

</details>

<details>
<summary><b>Your own address</b></summary>

It must use `https://`, except on this Mac and in your home network. A key is sent only to the address it was entered for, and redirects are not followed.

</details>

## Languages

Choose the language at the top of the settings, or say for example *"switch to German"*. It sets the texts, the language Kinetika listens for and the language of its answers.

| | Languages |
|---|---|
| Speech is recognised on the Mac, or by Google if you add a key | English, Bulgarian, Croatian, Czech, Danish, Dutch, Estonian, Finnish, French, German, Greek, Hungarian, Italian, Latvian, Lithuanian, Polish, Portuguese, Romanian, Russian, Slovak, Spanish, Swedish, Ukrainian |
| Speech is recognised only by Google: needs a Google key and the internet (typing works without them) | Arabic, Chinese (Simplified, Mandarin), Japanese, Korean, Norwegian, Turkish |

The models on the Mac do not understand every language equally well. In their authors' tests Italian, Spanish, English, German, Portuguese and French had the fewest mistakes; Danish, Latvian, Lithuanian and Greek the most. For Greek the first model alone is weak, so download the second one too, or use Google.

In English, simple requests can start while you are still speaking. In the other languages work starts when the sentence ends.

> [!NOTE]
> **The translations were made by Claude Code (Claude Opus 5.6), so some of them may be inaccurate.** Sorry in advance! If something sounds wrong in your language, please [tell me](https://github.com/Princese16/kinetika/issues).

To fix a translation yourself: each language has its own file in `Sources/KinetikaCore/Languages`: an English line, and under it the translation. The words for stopping, confirming and dangerous buttons are in `Words.swift` there. `./test.sh` checks that nothing is missing.

## Permissions

| Permission | Why | Needed? |
|---|---|---|
| Accessibility | To read the text and buttons of the front window, press and type | Yes |
| Microphone | To hear your requests | Only for voice |
| Screen Recording | To see the screen when text alone is not enough, and for screenshots and recordings you ask for | Recommended |
| Camera | Only when you want to show it something; it turns off right after, or 40 seconds after the last thing if you show several | No |
| Downloads folder | Only for rules about finished downloads | No |

## What leaves your Mac

Kinetika has no server of its own, and nothing is sent to its makers. This is what leaves your Mac and what stays:

- **Voice.** Without a Google key your speech is recognised on this Mac. With a Google key and *Google is listening* on, your speech is sent to Google while Kinetika is on.
- **Thinking.** The AI you chose gets your request, today's earlier requests and where they happened (app, window title, address), the names of your installed apps, remembered facts, and the text and button names of the front window. That includes e-mails, messages or documents that are open there. If text is not enough and you allowed Screen Recording, it also gets a picture of the screen, which shows everything visible at that moment.
  With Ollama or LM Studio this stays on your Mac.
- **If the chosen AI reaches its limit**, only the ones you marked with *May take over* carry on, and they get the same things. None is marked at first.
- **Faster button finding (Decision 2)** is off by default. When on, your request and the text of the front window also go to Google.
- **Background search** is done by Claude, and only if Claude is in use or may take over. It searches the web and reads pages. E-mail addresses are removed from the request first, and the model is told not to search for personal details.
- **Kept on this Mac**, unencrypted, in `~/Library/Preferences/io.github.kinetika-mac.app.plist`: settings, remembered facts, rules, learned tasks (with the words you asked in), notes from the last search, token counts and a short technical list of recent errors. An error entry can contain a piece of a model's reply.
- **Videos and recordings.** When you ask for a place in one, the chosen AI gets the text that may fit (or a sheet of small frames), not the sound or the video. The text of your own recordings is made on this Mac and kept, unencrypted, for 30 days in `~/Library/Application Support/Kinetika/recordings`.
- **Remembered facts.** When there are too many, the chosen AI gets the list once to say which facts mean the same, so that they can be joined before the oldest are dropped. This happens only while Kinetika is on. With an API key it is one more small paid request.
- **YouTube.** To read what is said in a video, Kinetika opens its page once more in the background, without your account, sound or picture.
- **What was on the screen** is off by default. When you turn it on, the text of the front window is kept for 10 minutes while Kinetika is on, only in this Mac's memory and never on the disk. Password and sign-in windows and private browser windows are skipped, but no such list is complete, so other private text can be in it. Nothing of it is sent by itself: when you ask about something you saw, the chosen AI gets only the parts that fit your question. You can have it forgotten at any time.
- **Kept only in memory:** today's requests, and for up to 10 minutes the photos of things you showed to the camera.
- **Pictures** of the screen are not kept. Codex receives a picture through a temporary file that is deleted right after the answer. Screenshots and recordings you ask for are saved to your Desktop.
- **Keys** are kept only in the macOS keychain, never in files, logs or command arguments.
- **Voice models** are downloaded from Hugging Face into `~/Library/Application Support/FluidAudio`.

To remove everything: delete the keys in the settings, then the app, the settings file and, if no other app uses it, the `FluidAudio` folder.

## Safety

- **It asks first.** Before it presses something that would **send, post, delete, buy or pay**, you confirm with a button or in your own words. *"Go on then"* means yes, *"no, make it bigger first"* means a change. For money you have to say it clearly: *"yes, buy"*. On a page that looks suspicious only the button counts.
- **You can always stop it.** Say "stop" or press Esc twice. If you click or type somewhere yourself, it pauses.
- **It stays away from passwords.** It does not touch password fields, password managers or macOS permission prompts.
- **No tools for the AI.** The subscription programs are used only for answers. If a model tries to run a command or change a file through them, Kinetika stops it.
- **While it is on, it treats everything it hears as meant for it.** If you are talking to other people, turn it off, or turn on *React only to the name "Kinetika"*.

**On a whiteboard** it asks only before it erases the whole board; smaller changes can be undone.

Two things it does without asking: it presses **Enter** when a request needs it, and in some chat apps Enter sends the message; and it may clear spreadsheet cells that it filled in itself since it was started, as long as nobody has changed them.

Found a security problem? See [SECURITY.md](SECURITY.md).

## Known limits

- Tested on one Mac. Other macOS versions, several screens and other keyboard layouts may bring surprises.
- The options with an API key (OpenAI, Claude, DeepSeek, OpenRouter), the Grok, GitHub Copilot and Google AI plans, Ollama, LM Studio and your own address are new in this version and have been tested only against simulated services and programs.
- Whiteboards work only with Excalidraw, and have been tried on the real page in a test window, with the ChatGPT plan. While it reads or draws, the board must stay in front.
- Weaker models, above all small local ones, may misunderstand the instructions or answer in a form Kinetika cannot use. Models marked "text only" do not see pictures of the screen.
- Apps that do not describe their buttons to other apps can only be handled from a picture, which is slower and less exact.
- It is not a safety barrier. A web page can contain text meant to trick an AI model. Kinetika treats what is on the screen as data and asks before important steps, but no such protection is perfect.
- The translations were made with an AI model and most have not been checked by native speakers. Recognition of real speech has not been tried in the app in most languages either. Rare error messages and the names of the self-check steps are still in English in most languages.
- *Send*, *buy*, *delete* and similar buttons are recognised in all 29 languages, but the lists of words cannot be complete. In any other language Kinetika relies more on the AI model to notice that it should ask you first, so watch more closely.
- Long jobs with a strong model use many tokens. *Two models* and lower effort cost less.

## FAQ

**Is it free?** Kinetika is. The AI you connect may cost money: your subscription, or what the service charges for the API. Models on your own Mac are free.

**Do I need an API key?** No. You can use a subscription you already have, or a local model.

**Does it work without the internet?** With a model on your Mac and on-device speech recognition, thinking and listening do. Jobs on websites of course need the internet.

**Will it take over my mouse?** It has its own green pointer, and for some things, such as dragging, it needs yours for a moment. As soon as you click or type yourself, it pauses.

**Intel Mac?** Not supported.

**Windows or Linux?** Planned, see [Platforms](#platforms).

## Roadmap

- Try every AI connection with the real services, and on more Macs.
- Windows and Linux versions.
- A download signed and notarised by Apple, so that macOS opens it without a warning.
- Translations checked by native speakers.

## How it was made

I built Kinetika with the help of [Claude Code](https://claude.com/claude-code), first with Claude Opus 5.5 and later with Claude Opus 5.6. I decided what it should do and how it should feel, and tried it out on my own Mac; Claude Code helped write the code, the tests and the translations.

It is still a beta, so you will probably run into a bug or an odd sentence. If you do, please tell me.

## Feedback

I'm happy to get any criticism and feedback, good or bad: it helps make Kinetika better. [Open an issue](https://github.com/Princese16/kinetika/issues) and say what broke, what annoyed you or what you miss. Better translations and code are welcome too: see [CONTRIBUTING.md](CONTRIBUTING.md).

## Code

`KinetikaCore` holds the rules and the flow and has no access to the screen, `KinetikaKit` the screen, voice and AI services, `Kinetika` the app and its windows. `KinetikaFixture` is the test window for the self-check.

The pictures on this page are drawn by the app itself with invented content: `swift build && .build/debug/Kinetika --pictures DIR --page -language en`.

## Licence

[MIT](LICENSE). Other people's work used here is listed in [NOTICE.md](NOTICE.md).

Kinetika is an independent project. It is not made, endorsed or supported by Anthropic, Apple, GitHub, Google, Microsoft, OpenAI or xAI; their product names are used only to say what Kinetika works with.
