# Qwen4-Runner

One PowerShell script that runs Qwen4 35B-A3B locally with [Basalt](https://github.com/jesdga95/basalt) on an
RTX 50-series card. You can use it in [Claude Code](https://claude.com/claude-code),
[Hermes Agent](https://github.com/NousResearch/hermes-agent), [OpenCode](https://github.com/anomalyco/opencode) or Basalt's
own web chat.

The first run sets everything up, asking before each install. Later runs skip setup and go straight to the menu.
For Muse Glimmer 1.5, see [MuseGlimmer-Runner](https://github.com/meamdumy/MuseGlimmer-Runner).

## You need

- An NVIDIA **RTX 50-series** (Blackwell) GPU with a current driver. An 8 GB card is enough.
- About **40 GB** of free disk space for the model.
- **32 GB of RAM** or more is recommended. Parts of the model that don't fit on the GPU run from RAM.
- Windows 10 or 11.

Setup installs everything else for you:

- Basalt
- Python 3.12, if you don't have it
- NVIDIA's CUDA 13 libraries (about 600 MB, kept inside the app folder; no CUDA toolkit needed)
- The Visual C++ runtime, if it's missing
- Claude Code, if you don't have it
- The model, saved in LM Studio's models folder unless you choose another one. The recommended one is
  [Qwen4 35B-A3B abliterated NVFP4](https://huggingface.co/SC117/Qwen4-35B-A3B-abliterated-Basalt), about 34 GB
- The DFlash 2 drafter, which makes generation faster, especially for code. The recommended model already includes it

Hermes Agent and OpenCode are installed only the first time you pick them: Hermes with Nous Research's official
installer, and OpenCode with its official npm package (`@opencode/cli`), or its official Windows download if Node.js
isn't installed.

## Install

Open PowerShell in the folder where you want to keep the script, then run:

```powershell
irm https://raw.githubusercontent.com/meamdumy/Qwen4-Runner/main/qwen4-run.ps1 -OutFile qwen4-run.ps1; powershell -NoProfile -ExecutionPolicy Bypass -File .\qwen4-run.ps1
```

Setup first asks where to make the `Qwen4-Runner` folder and where to put the model: LM Studio's models folder, the
`Qwen4-Runner` folder, or any other folder, for example on a second drive. It asks about the model only the first time, and only
if you don't have one yet. You can change the folder later in **Basalt Settings** > Runner > Models folder, but the script doesn't
move the files for you.

It then installs everything and creates seven desktop shortcuts:

- **Basalt** asks which way to run the model.
- **Claude Code + Basalt** starts Basalt and opens Claude Code with the Qwen check.
- **Hermes + Basalt** starts Basalt and opens Hermes Agent. It installs Hermes the first time.
- **OpenCode + Basalt** starts Basalt and opens OpenCode. It installs OpenCode the first time.
- **OpenCode Web + Basalt** opens OpenCode as a web page, on this PC and your other devices.
- **Basalt Chat** opens the web chat directly.
- **Basalt Settings** changes the defaults.

If you installed before a shortcut existed, the next launch adds the missing ones. It also gives the shortcuts their own icons.

If you downloaded the file from the browser instead, run `Unblock-File .\qwen4-run.ps1` once before starting it.

## Ways to run it

The **Basalt** shortcut asks which of these you want:

1. **Claude Code with the Qwen check.** Before each command, and before each file change outside
   `Documents\Claude-work`, Qwen is asked whether it could harm the PC. Safe work runs without prompts, and harmful
   commands are blocked. Fixed rules always block a few things, whatever Qwen says:
   - reading credentials and SSH keys
   - disk and boot changes
   - Windows system folders
   - registry edits
   - deleting whole drives or the user folder
2. **Claude Code with `--dangerously-skip-permissions`.** It never asks you anything. The Qwen check still runs.
3. **Claude Code that asks before commands.** This is Claude Code's normal behavior, with no Qwen check.
4. **Hermes Agent.** Hermes uses its own "smart" approvals: Qwen rates each risky command. Low-risk commands run,
   dangerous ones are refused, and unclear ones ask you. If Hermes is already set up for another provider, that setup
   is left alone and Basalt is used for that launch only.
5. **Hermes Agent with `--yolo`.** It never asks before commands. Hermes still refuses its own hard-blocked list,
   such as formatting a drive.
6. **OpenCode.** It asks you before it runs a command or changes a file. The script points OpenCode at Basalt with a
   project config in `Documents\Claude-work\.opencode\opencode.jsonc`, so your global OpenCode setup is not changed.
   If you put your own config at that path, the script leaves it alone.
7. **OpenCode that never asks.** This is OpenCode's own default: it runs commands and edits files freely.
8. **OpenCode as a web page**, here and on your other devices (see below). It asks you first.
9. **OpenCode as a web page, always allow.** The same page, but it runs commands and edits files freely.
10. **Basalt's web chat** in your browser.

You can also pick a mode from the command line: `-Claude`, `-SkipPermissions`, `-Manual`, `-Hermes`
(`-Hermes -SkipPermissions` for `--yolo`), `-OpenCode` (`-OpenCode -SkipPermissions` for no prompts), `-OpenCodeWeb`
(`-OpenCodeWeb -SkipPermissions` to always allow) or `-Web`. Other options:

- `-Settings` changes the defaults.
- `-Status` shows what is installed and running.
- `-Stop` stops the server and frees the GPU.
- `-Setup` runs setup again.
- `-Update` installs the newest Basalt.

## OpenCode as a web page, on your other devices too

Pick **OpenCode web page** in the menu, use the **OpenCode Web + Basalt** shortcut, or run `qwen4-run.ps1 -OpenCodeWeb`. The script starts the
model and OpenCode's own web page, and signs your browser in. If [Tailscale](https://tailscale.com/download) is installed
and connected, your other Tailscale devices can open the page as long as the window stays open. Nothing is opened to the
internet or in Windows Firewall.

To sign in on another device, press **L** in the PC's window: it shows a link that signs in one
device and works for five minutes. Without a sign-in, the page only says that it finds no server.

- **Whoever is signed in can run commands on your PC.** The first start makes a random password. You can change it in
  Settings > OpenCode web page, and it is saved only in `settings.json` on your PC.
- OpenCode asks on the page before it runs a command or changes a file. To stop the questions, pick **Web page, always allow** in the
  menu. For the **OpenCode Web + Basalt** shortcut, turn them off in Settings > OpenCode web page. Either way, every signed-in
  device can then change files and run commands on your PC without a question.
- The page only offers the model on your PC. OpenCode's own cloud models are switched off there unless you turn them on.
- Keep the PC awake. The page stops when it sleeps.

## Settings

Open **Basalt Settings**, run `-Settings`, or pick **Settings** in the harness menu. Changes apply at the next launch, and
Basalt restarts by itself when it has to.

| Group | What you can change |
|---|---|
| AI model | model, context size, auto-compact, thinking effort, temperature, top P, top K, min P, repetition penalty, longest reply, image input, drafter, context memory format, and whether to ask for the model and context each time |
| Harness | default harness, whether to ask each time, work folder, extra options for Claude Code, Hermes and OpenCode, what to do when the harness closes |
| OpenCode web page | password, whether to ask before commands, cloud models, Tailscale, port |
| Runner | port, network access, unload when idle, models folder, extra Basalt options |

One entry puts everything back to the defaults. The API key and downloads are under `-Setup`.

## Please read

- **The recommended model is *abliterated*.** Its refusals have been removed, so it will try to do whatever it is
  asked.
- **The Qwen check is a best-effort filter, not a guarantee.** The model can be wrong. Before the fixed rules were
  added, it let through 2 of 10 harmful test commands. Every decision is written to `guard.log` in the app folder.
- **Context sizes go from 64K to 1M tokens, but your card may hold less.** After the model loads, the script asks Basalt how
  many tokens really fit, shows that as **Limit**, and gives OpenCode, Claude Code and Hermes the real number, so they
  shorten a long chat before Basalt refuses it. The next time, the menu shows it beside the sizes that don't fit.
- **Long chats are summed up by themselves (auto-compact)** when the context is 95% full, in Claude Code, OpenCode, its web page and
  Hermes. Change the percentage or turn it off in Settings > AI model. If chats fail to compact, or you open big files with a small
  context, try 80%: the summary has to fit into what is left. Basalt's own web chat doesn't have it.
- Basalt serves one request at a time. If something else is using it, other requests wait their turn.
- **With the recommended model and 32 GB of RAM, use 64K or 256K rather than 128K.** At 128K, Basalt ran out of memory on a
  28,000-token document in both of our tries. It did not at 64K, 256K, 512K or 1M.

## The two Qwen4 models

Setup offers two uncensored Qwen4 models. We measured both on an RTX 5060 Ti 8 GB with 32 GB of RAM, at 256K context with
DFlash 2:

| | NVFP4 (recommended) | IQ3_XXS |
|---|---|---|
| Download | about 34 GB | about 30 GB |
| Right answers, out of 200 questions | 181 | 175 |
| Writing a story | 93 tokens/s | 100 tokens/s |
| Writing a web page | 109 tokens/s | 121 tokens/s |
| Writing after a 200,000-token document | 48 tokens/s | 64 tokens/s |
| Tokens the card really held at 512K | about 285,000 | about 340,000 |
| Out-of-memory crashes | 2, both at 128K | none |

The accuracy gap is small enough that it could be luck. Pick IQ3_XXS if you work with very long documents or are short on
RAM.

This project isn't affiliated with Basalt, Qwen, NVIDIA, Nous Research, OpenCode or Anthropic.

## License

[MIT](LICENSE). The license covers the scripts only. Basalt, the model and the other software that setup downloads
each come with their own licenses.
