# Qwen4-Runner

One script that runs Qwen4 35B-A3B locally with [Basalt](https://github.com/jesdga95/basalt) on an RTX 50-series card. There is one
for **Windows** (`qwen4-run.ps1`) and one for **Ubuntu** (`qwen4-run.py`). You can use the model in
[Claude Code](https://claude.com/claude-code), [Hermes Agent](https://github.com/NousResearch/hermes-agent),
[OpenCode](https://github.com/anomalyco/opencode) or Basalt's own web chat.

The first run sets everything up and asks before it installs something on your PC. Later runs go straight to the menu.
For Muse Glimmer 1.5, see [MuseGlimmer-Runner](https://github.com/meamdumy/MuseGlimmer-Runner).

## You need

- An NVIDIA **RTX 50-series** (Blackwell) GPU. An 8 GB card is enough. On Windows, it needs a current driver; on Ubuntu, setup installs it.
- About **40 GB** of free disk space for the model.
- **32 GB of RAM** or more is recommended. Parts of the model that don't fit on the GPU run from RAM.
- Windows 10 or 11, or Ubuntu 24.04 or newer (also Ubuntu Cinnamon and the other flavours).

Setup installs everything else for you:

- Basalt
- NVIDIA's CUDA 13 libraries (400 to 600 MB, kept inside the app folder; no CUDA toolkit needed)
- What your system is missing. Windows: Python 3.12 and the Visual C++ runtime. Ubuntu: NVIDIA's driver, git and curl
- Claude Code, Hermes Agent and OpenCode, each with its official installer. On Windows, Hermes and OpenCode come the first time you
  pick them. On Ubuntu you choose: all of them during setup, or each one the first time you pick it
- The model. The recommended one is
  [Qwen4 35B-A3B abliterated NVFP4](https://huggingface.co/SC117/Qwen4-35B-A3B-abliterated-Basalt), about 34 GB
- The DFlash 2 drafter, which makes generation faster, especially for code. The recommended model already includes it

## Install on Ubuntu

Open a terminal and run:

```bash
wget -O qwen4-run.py https://raw.githubusercontent.com/meamdumy/Qwen4-Runner/main/qwen4-run.py && python3 qwen4-run.py
```

Setup asks its questions first and then works by itself. If NVIDIA's driver is missing, it installs that first and offers to restart
the PC; afterwards, open **Basalt** on your desktop and the setup goes on. Ubuntu asks for your password for the driver, git, curl and
Tailscale. Everything else needs no password and stays in your home folder.

To get a newer version of the script later, run the same command again.

You get the same nine entries as on Windows (see below), in your apps and on your desktop.

**Windows on the same PC?** Setup looks for the model on the Windows drive. It can copy it to Ubuntu, so nothing is downloaded again,
or use it from there. The Windows drive is only read, never changed.

To remove it all, delete the `Qwen4-Runner` folder, the file `.qwen4-runner` in your home folder, and the `qwen4-runner-*.desktop` files
on your desktop and in `~/.local/share/applications`. Claude Code, Hermes and Tailscale are normal installs of their own.

## Install on Windows

Open PowerShell in the folder where you want to keep the script, then run:

```powershell
irm https://raw.githubusercontent.com/meamdumy/Qwen4-Runner/main/qwen4-run.ps1 -OutFile qwen4-run.ps1; powershell -NoProfile -ExecutionPolicy Bypass -File .\qwen4-run.ps1
```

Setup first asks where to make the `Qwen4-Runner` folder and where to put the model: LM Studio's models folder, the
`Qwen4-Runner` folder, or any other folder, for example on a second drive. It asks about the model only the first time, and only
if you don't have one yet. You can change the folder later in **Basalt Settings** > Runner > Models folder, but the script doesn't
move the files for you.

It then installs everything and creates nine desktop shortcuts:

- **Basalt** asks which way to run the model.
- **Claude Code + Basalt** starts Basalt and opens Claude Code with the Qwen check.
- **Hermes + Basalt** starts Basalt and opens Hermes Agent. It installs Hermes the first time.
- **OpenCode + Basalt** starts Basalt and opens OpenCode. It installs OpenCode the first time.
- **OpenCode Web + Basalt** opens OpenCode as a web page, on this PC and your other devices.
- **OpenCode Phone + Basalt** shows the code to scan with OpenCode's phone app.
- **Hermes Remote + Basalt** lets Hermes Light on your other computers use Hermes on this PC.
- **Basalt Chat** opens the web chat directly.
- **Basalt Settings** changes the defaults and the API key.

If you installed before a shortcut existed, the next launch adds the missing ones. It also gives the shortcuts their own icons.

If you downloaded the file from the browser instead, run `Unblock-File .\qwen4-run.ps1` once before starting it.

## Ways to run it

The menu is the same on both systems. The **Basalt** shortcut asks which of these you want:

1. **Claude Code with the Qwen check.** Before each command, and before each file change outside
   `Documents\Claude-work`, Qwen is asked whether it could harm the PC. Safe work runs without prompts, and harmful
   commands are blocked. Fixed rules always block a few things, whatever Qwen says:
   - reading credentials and SSH keys
   - disk and boot changes
   - system folders, and registry edits on Windows
   - deleting whole drives or the user folder
   - turning off protection, or switching the PC off
   - commands that hide what they do

   You are asked about some things even if Qwen allows them: running as administrator, running a download, sending files away,
   `git push --force`, and changes outside the work folder.
2. **Claude Code with `--dangerously-skip-permissions`.** It never asks you anything. The Qwen check still runs, and blocks what it
   would otherwise ask you about, except harmless things such as saving a new file on your desktop.
3. **Claude Code that asks before commands.** You approve commands and file changes yourself. There is no Qwen check.
4. **Hermes Agent.** Hermes uses its own "smart" approvals: Qwen rates each risky command. Low-risk commands run,
   dangerous ones are refused, and unclear ones ask you. If Hermes is already set up for another provider, that setup
   is left alone and Basalt is used for that launch only.
5. **Hermes Agent with `--yolo`.** It never asks before commands. Hermes still refuses its own hard-blocked list,
   such as formatting a drive.
6. **Hermes for your other computers**, with the Hermes Light app (see below).
7. **OpenCode.** It asks you before it runs a command or changes a file. The script points OpenCode at Basalt with a
   project config in `Documents\Claude-work\.opencode\opencode.jsonc`, so your global OpenCode setup is not changed.
   If you put your own config at that path, the script leaves it alone.
8. **OpenCode that never asks.** This is OpenCode's own default: it runs commands and edits files freely.
9. **OpenCode as a web page**, here and on your other devices (see below). It asks you first.
10. **OpenCode as a web page, always allow.** The same page, but it runs commands and edits files freely.
11. **OpenCode's phone app** (see below). It asks you first, unless you turn that off in Settings.
12. **Basalt's web chat** in your browser.

You can also pick a mode from the command line:

| Windows | Ubuntu | |
|---|---|---|
| `-Claude` | `--claude` | Claude Code with the Qwen check |
| `-SkipPermissions` | `--skip-permissions` | Claude Code that never asks |
| `-Manual` | `--manual` | Claude Code that asks before commands |
| `-Hermes` | `--hermes` | Hermes. Add the never-asks option for `--yolo` |
| `-OpenCode` | `--opencode` | OpenCode. Add the never-asks option for no prompts |
| `-OpenCodeWeb` | `--opencode-web` | OpenCode as a web page. Add the never-asks option to always allow |
| `-OpenCodePhone` | `--opencode-phone` | OpenCode for its phone app. Add the never-asks option to always allow |
| `-HermesRemote` | `--hermes-remote` | Hermes for your other computers |
| `-Web` | `--web` | Basalt's web chat |
| `-Settings` | `--settings` | change the defaults or the API key |
| `-Status` | `--status` | what is installed and running |
| `-Stop` | `--stop` | stop the server and free the GPU |
| `-Setup` | `--setup` | run setup again |
| `-Update` | `--update` | install the newest Basalt |

For example `.\qwen4-run.ps1 -OpenCode -SkipPermissions`, or `python3 qwen4-run.py --opencode --skip-permissions`.

## OpenCode as a web page, on your other devices too

Pick **Web page** in the menu, use the **OpenCode Web + Basalt** shortcut, or start the script with `-OpenCodeWeb` (Ubuntu:
`--opencode-web`). The script starts the model and OpenCode's own web page, and signs your browser in. If
[Tailscale](https://tailscale.com/download) is installed and connected, your other Tailscale devices can open the page as long as the
window stays open. Nothing is opened to the internet or in your firewall. On Ubuntu, the script can install and connect Tailscale for you.

To sign in on another device, press **L** in the PC's window: it shows a link that signs in one
device and works for five minutes. Without a sign-in, the page only says that it finds no server.

- **Whoever is signed in can run commands on your PC.** The first start makes a random password. You can change it in
  Settings > Remote access, and it is saved only in `settings.json` on your PC.
- OpenCode asks on the page before it runs a command or changes a file. To stop the questions, pick **Web page, always allow** in the
  menu. For the **OpenCode Web + Basalt** shortcut, turn them off in Settings > Remote access. Either way, every signed-in
  device can then change files and run commands on your PC without a question.
- The page only offers the model on your PC. OpenCode's own cloud models are switched off there unless you turn them on.
- Keep the PC awake. The page stops when it sleeps.

## OpenCode on your phone

1. On the phone, install the OpenCode app from [opencode.ai/mobile](https://opencode.ai/mobile) and the [Tailscale](https://tailscale.com/download)
   app. Connect Tailscale on the phone and on this PC, with the same account.
2. On this PC, pick **Phone app** in the menu, or use the **OpenCode Phone + Basalt** shortcut.
3. Scan the QR code with the OpenCode app. A code works once, for five minutes; press **N** for a new one.

This works from anywhere, not only on your Wi-Fi: Tailscale connects the phone straight to this PC, encrypted. Nothing is opened to the internet.

- **A connected phone can run commands on your PC.** OpenCode asks on the phone first, unless you turn that off.
- The access ends when you close the window.
- **Without Tailscale on the phone:** pick **OpenTunnel** in Settings > Remote access > How the phone app connects. That is
  `opencode pair --remote`: OpenCode's own tunnel over the internet, encrypted and behind a password. When we tried it on 1 January 2027, the tunnel
  was broken and no device could connect. Plain `opencode pair --remote` stays on for every later start of OpenCode; the script keeps it in a
  settings folder of its own, so your normal OpenCode stays as it is.

## Hermes on your laptop

Hermes runs on this PC, with your model, and **Hermes Light** on the laptop is only the window to it.

1. Install [Hermes Light](https://hermes-agent.nousresearch.com/desktop) on the laptop, and [Tailscale](https://tailscale.com/download) on both
   computers, with the same account.
2. On this PC, pick **For Hermes Light** in the menu, or use the **Hermes Remote + Basalt** shortcut. It shows an address and the user name
   `hermes`. Press **P** to see the password.
3. On the laptop, open Settings > Machines > Add connection > Remote machine, type the address, pick **Sign in** and use that user name and password.

Only devices on your own Tailscale network can reach it, only with the password, and only while the window is open. Whoever signs in can run
commands on this PC. The normal Hermes Desktop app can connect in the same way.

## Settings

Open **Basalt Settings**, or pick **Settings** in the menu. Changes apply at the next launch, and
Basalt restarts by itself when it has to.

| Group | What you can change |
|---|---|
| AI model | model, context size, auto-compact, thinking effort, temperature, top P, top K, min P, repetition penalty, longest reply, image input, drafter, context memory format, and whether to ask for the model and context each time |
| Harness | default harness, whether to ask each time, work folder, extra options for Claude Code, Hermes and OpenCode, what to do when the harness closes |
| Remote access | password, whether to ask before commands, cloud models, Tailscale, how the phone app connects, ports |
| Runner | port, network access, API key, unload when idle, models folder, extra Basalt options |

**Changing the API key:** type or paste your own, or press `-` to have a new one made. The next launch restarts Basalt with it. Everything
the script opens gets the key by itself, but close programs that are still open and open them again. On your other devices, type in the
new key.

One entry puts everything back to the defaults, except the API key and your models. Downloads are under `-Setup` (Ubuntu: `--setup`).

## Please read

- **The recommended model is *abliterated*.** Its refusals have been removed, so it will try to do whatever it is
  asked.
- **The Qwen check is a best-effort filter, not a guarantee.** The model can be wrong: without the fixed rules, it let through
  7 of 20 harmful test commands. A script that an agent writes and then starts is not looked into. Every decision is written to `guard.log` in the app folder.
- **Context sizes go from 64K to 1M tokens, but your card may hold less.** After the model loads, the script asks Basalt how
  many tokens really fit, shows that as **Limit**, and gives OpenCode, Claude Code and Hermes the real number, so they
  shorten a long chat before Basalt refuses it. The next time, the menu shows it beside the sizes that don't fit.
- **Long chats are summed up by themselves (auto-compact)** when the context is 95% full, in Claude Code, OpenCode, its web page and
  Hermes. Change the percentage or turn it off in Settings > AI model. If chats fail to compact, or you open big files with a small
  context, try 80%: the summary has to fit into what is left. Basalt's own web chat doesn't have it.
- Basalt serves one request at a time. If something else is using it, other requests wait their turn.
- **On Windows with the recommended model and 32 GB of RAM, use 64K or 256K rather than 128K.** At 128K, Basalt v0.7.3 ran out of
  memory on a 28,000-token document in both of our tries. It did not at 64K, 256K, 512K or 1M. On Ubuntu with Basalt v0.11.0 the same
  test went through.
- **How the Ubuntu version was tested:** setup and the model on a PC that runs Ubuntu Cinnamon 26.04. Claude Code, Hermes and OpenCode with
  the real model so far only on Ubuntu 26.04 inside Windows (WSL2), with an RTX 5060 Ti 8 GB. Opening the web page through Tailscale was
  only tested with a stand-in for Tailscale. If something doesn't work for you, please report it.

- **How the remote modes were tested:** on Windows with the real model. OpenCode's Android app connected and worked over Wi-Fi. The Linux version ran
  with stand-ins on Windows, with the real OpenCode, Hermes and Tailscale, not yet on a real Ubuntu PC.

## The two Qwen4 models

Setup offers two uncensored Qwen4 models. We measured both on Windows, on an RTX 5060 Ti 8 GB with 32 GB of RAM, at 256K context with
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
