# Voice Inbox

A voice memo app for Mac. Speak, and it saves a text file. Voice Inbox transcribes audio on your Mac. You can also send new transcripts to an AI agent.

![Press the shortcut, speak, and press it again. The memo is saved as text.](docs/steps.svg)

It understands 14 languages: Arabic, Chinese (written in simplified characters), Dutch, English, French, German, Greek, Italian, Japanese, Korean, Polish, Portuguese, Spanish, and Vietnamese.

## Install

Paste this line into the **Terminal** app and press Enter.

```sh
curl -LsSf https://raw.githubusercontent.com/DongHyeon0729/voice-inbox/main/install.sh | sh
```

| Item | Requirement |
| --- | --- |
| Mac | Apple silicon (M1 or later), macOS 15 or later |
| Free space | About 4 GB |
| Download | About 2.6 GB, only the first time |

If the download stops, run the same line again. It continues where it stopped.

To update, quit Voice Inbox and run the same line. Your Mac may ask for microphone access again.

## Use

1. Press **Control + Option + R** and speak. The first time, allow microphone access.
2. Press the same keys again.
3. After a moment, click the icon in the menu bar and choose **Show Last Memo**. The text files are in the `inbox` folder of your home folder.

You can start the next recording while the last one is being transcribed.

## Settings

Click the waveform icon in the menu bar.

| Menu | What it does |
| --- | --- |
| Show Last Memo | Shows the file that was just saved. |
| Change Memo Folder | Saves the next recordings to another folder. If you choose a synced folder such as iCloud, the text is uploaded. |
| Also Save SRT Subtitles | Also saves a subtitle file with times. |
| Spoken Language | Sets the language you speak. At first it is the language of your Mac, if the app supports it. **Detect Automatically** can mistake very short memos for another language. |
| Send to AI | Chooses an agent, model, and reasoning effort. Automatic sending is off by default. |
| Open at Login | Starts the app when you log in. |

The app name is always **Voice Inbox**. Menus appear in English or Korean based on your Mac's language settings.

## Send new transcripts to an AI agent

When you enable automatic sending, the selected agent receives the full text of each new memo as a prompt.
The audio stays on your Mac. Your provider's data policies, usage limits, and charges apply.

[Grok saves conversations](https://docs.grok.com/build/features/sessions). Antigravity can also retain conversation history.
Review any [Grok hooks](https://docs.grok.com/build/features/hooks) or [Antigravity hooks](https://antigravity.google/docs/hooks/) you have configured. These automations can share your transcript with other services.

1. Install the latest command-line tool for [Codex](https://developers.openai.com/codex/cli/), [Claude Code](https://code.claude.com/docs/en/quickstart), [Antigravity](https://antigravity.google/docs/getting-started/?tab=cli), or [Grok Build](https://docs.grok.com/build/overview).
2. Open **Send to AI** in the menu bar and choose one agent. Voice Inbox uses the account signed in to that tool.
3. If you see **Signed out**, choose **Sign In via Terminal** and follow the prompts. Return to Voice Inbox and check for **Signed in**.
4. Choose a model or enter its ID. Choose a reasoning effort the model supports, or keep **Default**.
5. Turn on **Send New Recordings as Text** and choose **Done**.

For timestamps, turn on **Also Save SRT Subtitles** before recording. Voice Inbox sends the saved SRT in full when this option is on. Otherwise it sends the plain text. It adds no instructions, so say what you want the agent to do in the recording.

Each memo starts a separate request in a temporary folder with restricted tools. You can keep recording while the agent works. Choose **Show Last AI Reply** to find the `.ai.md` file beside your memo.

Turning off automatic sending or changing agents cancels pending sends. A request that has already started can still finish. Voice Inbox never sends earlier memos, interrupted recordings, or recordings recovered at launch automatically.

<details>
<summary>Troubleshooting</summary>

| Problem | Solution |
| --- | --- |
| The icon is not in the menu bar. | Open **Voice Inbox** again from Spotlight. |
| Recording does not start. | Choose **Open Microphone Settings** in the menu and allow Voice Inbox. |
| The memo is in the wrong language. | Choose your language in **Spoken Language**, then record the memo again. |
| A memo was not saved. | Change the memo folder and choose **Save All Failed Recordings to the Current Folder**. |
| No speech was recognized. | Choose **Open Kept Recordings** and listen to the recording. It stays there until you delete it. |
| No AI reply arrived. | Your memo is saved. Check the sign-in, model, and effort. Retry from the menu before quitting. A retry sends another request and can count toward usage again. |
| An AI reply could not be saved. | Check the folder and choose **Retry Saving Reply** before quitting. This saves the reply without sending another request. |

</details>

<details>
<summary>Uninstall</summary>

1. Choose **Quit Voice Inbox** in the menu.
2. Move **Voice Inbox** from the Applications folder to the Trash.
3. In Finder, choose **Go > Go to Folder**, enter `~/Library/Application Support/VoiceInbox`, and move that folder to the Trash too. If its `Pending` folder still has recordings that you want, move them out first.

Your saved memos stay where they are.

</details>

<details>
<summary>Development</summary>

You need the Xcode command line tools.

```sh
./build.sh                                # Makes .build/VoiceInbox.tar.gz.
./install.sh .build/VoiceInbox.tar.gz     # Installs the app that you built.
./Setup/check.sh                          # Transcribes synthetic English, Japanese, and Korean speech.
```

[Silero VAD](https://huggingface.co/mlx-community/silero-vad) finds the speech, and [Cohere Transcribe 2](https://huggingface.co/mlx-community/cohere-transcribe-2.0-8bit) turns it into text.

</details>

## License

[MIT](LICENSE). The models and programs that the installer downloads have their own licenses.
