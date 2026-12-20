# Qwen4-35B-A3B on a single RTX 5090, natively on Windows

[![License: MIT](https://img.shields.io/badge/License-MIT-blue)](LICENSE) [![Engine: Basalt](https://img.shields.io/badge/Engine-Basalt-000000)](https://github.com/jesdga95/basalt) [![Model: Hugging Face](https://img.shields.io/badge/Model-Hugging%20Face-FFD21E)](https://huggingface.co/jesdga/Qwen4-35B-A3B-Basalt)

This is the setup I use to run Qwen4-35B-A3B locally on one RTX 5090, shared in case it is
useful to you. It gives you a private chat API on your own machine that most AI coding tools
can talk to.

It runs natively on Windows with the Basalt engine. There is no Docker and no WSL, and you
are not installing a compiler or CUDA toolkit on your machine.

## Speed

The `Makefile` in this repo starts Basalt with the n-gram table kept in host RAM
(`--ple-io ram`), four parallel slots (`--max-running 4`) and an 8 GiB RAM cache for idle
conversations (`--conversation-cache-mib 8192`). The figures below were measured in December
2026 on my RTX 5090 at a 510 W power limit, driver 621.47, in a trial with `--ple-io ram`, one
slot and one request at a time. Ten short requests in one run:

| What | Result |
|---|---|
| Generating, per request | 568–1,135 tok/s |
| Reading a prompt of 1,000 or more new tokens | 25,382–34,321 tok/s |
| First token on a 23,314-token prompt | 679 ms |
| Follow-up turn with the same 8.4K-token prefix | 8,371 of 8,435 prompt tokens came from cache |
| Draft tokens accepted by speculative decoding | 30.0–82.2% per request |

These are single runs of short trial prompts, not a benchmark, so read the ranges as a rough
sense of speed and not as typical figures. All ten checks passed. The engine went from
loading to ready in 25 seconds. A second trial run that also had the 8 GiB conversation cache
on gave similar ranges (582–1,139 tok/s generating, 24,686–34,336 tok/s reading) and loaded in
19 seconds.

I have not benchmarked parallel requests. After adding the slots and the cache I only checked
that two chat requests sent at the same time both come back with text, and that one start
reached `"loaded": true` on `/health` 26 seconds after `make serve` began.

The alternative is `--ple-io direct`, which reads the table from the model file: in the same
trial it read long prompts at 13,020–15,949 tok/s (first token on the 23,314-token prompt
1,462 ms, generating 554–1,025 tok/s) and loaded in 4 seconds, for about 10.7 GiB less host
RAM. The `serve` target says where to change it.

## What you need

- **An RTX 5090.** Basalt targets NVIDIA Blackwell; this setup is only tested on that card.
- **Windows 10 1903 or newer, or Windows 11, x64.**
- **A current [NVIDIA driver](https://www.nvidia.com/download/index.aspx)** (R580 or newer).
- **The [Visual C++ v14 Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist)
  (x64).** Without it every Basalt executable exits silently (Basalt issue 3321).
- **[Git for Windows](https://git-scm.com/download/win)** — it provides `git`, `curl`,
  `unzip` and `sha256sum`. Run the commands below in its Git Bash terminal, not PowerShell.
- **GNU make**, which Git for Windows does not include, for example `choco install make`.
- **~34 GiB of free disk** — the model is 32.0 GiB, the downloads about 0.6 GiB and the engine
  install under `dist/` about 1.1 GiB.

**Host RAM.** With the n-gram table locked in RAM and one slot, the engine held 26.9 GiB of
working set once ready (private bytes 36.1 GiB, peak working set 27.5 GiB), and the lowest free
RAM seen on my 64 GB PC while it ran was 9.93 GiB. The four slots take more: in one start with
`--max-running 4` the engine held 33.5 GiB of working set (private bytes 37.9 GiB). The
conversation cache can add up to 8 GiB on top, but it fills only as idle conversations are
parked, and it keeps 2.5 GiB of RAM free. With `--ple-io direct` and one slot the engine held
16.3 GiB (private bytes 25.4 GiB, peak 16.8 GiB) and the lowest free RAM on my PC was 26.41
GiB. The NInfer Docker/WSL setup I compared it with held at least 36.3 GiB in its VM, a lower
bound because that host ran out of free memory; this setup no longer sits clearly under that
once the cache fills, and `direct` is the mode that does. Because Basalt runs natively, no
`.wslconfig` is needed.

## Running it

Run these commands from the folder that holds this `Makefile`:

```bash
make setup   # installs Basalt, cuBLAS, FFmpeg and Python, then downloads the ~32 GiB model — slow, but you only do it once
make serve   # starts the server
```

`make setup` is `make engine` and then `make model`. The engine step installs the pinned
Basalt v0.9.0 release, the cuBLAS DLLs it needs, the FFmpeg DLLs Basalt loads for video input
and Python 3.14 through uv, then lists Basalt's own `doctor` checks and fails if the driver,
GPU, cuBLAS or Python check fails. The model step downloads the model pack at one fixed
revision. The engine and Python live under `dist/` and the downloads under `downloads/`, so
deleting `dist/` removes the engine install. It can be interrupted and re-run; it picks up
where it left off. A file that is already there is not downloaded again or re-hashed, so a
re-run is quick. `make verify` does the full checksum check of the model. A download that
fails its checksum is deleted and fetched afresh on the next run. `make serve` refuses to
start if the engine or the model is missing.

The FFmpeg DLLs come from
[Gyan's 9.1 shared build](https://github.com/GyanD/codexffmpeg/releases/tag/9.1) (GPLv3) and
sit beside `basalt.exe`. With them in place `make serve` logs `video    on, FFmpeg 9` in its
start line; without them video input is off and everything else works.

The Python environment under `dist/` is not relocatable. If you move the folder, run
`make setup` again.

`make serve` needs a terminal that stays open, and it writes its log to `logs/serve.log`. It
refuses to start while Basalt is already running from this folder. Press Ctrl+C to stop it;
if it does not stop, run `make stop` from a second terminal. `make stop` ends Basalt and its
Python helper under `dist/` and says "Stopped Basalt.", or "Basalt is not running." when there
is nothing to stop.

## Checking it works

With the server running, in another terminal:

```bash
curl http://127.0.0.1:8080/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{
    "model": "qwen4-35b-a3b-nvfp4",
    "messages": [{"role": "user", "content": "Say hello in one sentence."}]
  }'
```

A reply means you are up. `curl http://127.0.0.1:8080/health` answers 200 with
`"loaded": true` once the model is loaded, and 503 while it is still loading.

## Using it

The server speaks the same API as OpenAI, so most tools that let you set a custom API
endpoint will work. Point them at `http://127.0.0.1:8080/v1`, use the model name
`qwen4-35b-a3b-nvfp4`, and put anything you like as the API key. The key is not checked unless
you start the server with `BASALT_API_KEY` set. Export it first, so it stays off every
command line, Basalt's included:

```bash
export BASALT_API_KEY=your-secret-here
make serve
```

Clients then have to send that value as their API key. Choose your own secret; never commit
it. `make serve BASALT_API_KEY=your-secret-here` works too, but then make's own command line
shows the key, so I prefer the export.

By default the server listens on `127.0.0.1` only, so only your own machine can reach it.

### Reaching it from another machine

To let other machines on your network connect, opt in explicitly, and give it a key:

```bash
export BASALT_API_KEY=your-secret-here
make serve BIND_ADDR=0.0.0.0
```

Without `BASALT_API_KEY`, `make serve` refuses to start when `BIND_ADDR` is anything other
than `127.0.0.1`.

For [pi](https://pi.dev), a package sets this up for you:

```bash
pi install npm:pi-localllm-provider
```

Then run `/localllm` inside pi, choose **＋ Add server**, and give it
`http://127.0.0.1:8080/v1`. It works out the rest on its own. After that you can start pi
directly on this model:

```bash
pi --model qwen4-35b-a3b-nvfp4
```

## Why it is fast

What is configured in the `Makefile`:

- **A 4-bit model (NVFP4).** The expert layers are stored as 4-bit NVFP4 and the dense weights
  at 8 bits (int8). Smaller numbers mean less memory traffic, which is what limits speed here.
- **A compressed memory cache (int8).** The conversation history is stored at reduced
  precision (`--kv int8`), leaving room for very long chats — a 262,144-token context
  (`--max-context 262144`).
- **Speculative decoding (DFlash2).** The model drafts ahead and the main model checks the
  drafts in one pass, with a verify window of 8. Easy guesses get accepted, surprising ones do
  not.
- **All experts on the card.** The experts stay resident in the 32 GB of VRAM, with 700 MiB
  held back for Windows (`--vram-reserve-mib 700`).
- **The n-gram table in RAM.** `--ple-io ram` locks that large table in host RAM at start, so
  long prompts are read faster (see the Speed section). It costs about 10.7 GiB of host RAM. To
  read it from the model file instead, change `--ple-io ram` to `--ple-io direct` in the
  `serve` target.
- **Parallel slots.** `--max-running 4` lets four requests run side by side instead of
  queuing, each in its own slot of up to 262,144 tokens. Clients that send a session header
  such as `x-session-id` or `x-claude-code-session-id` keep their conversation in the same
  slot. Starting four slots took only 0.18 GiB of VRAM, but their KV cache grows from the
  pool the expert cache shares, so long conversations running side by side can push experts
  out of VRAM. The four slots also raised the engine's host RAM (see Host RAM above). I have
  not benchmarked parallel speed. Change the number in the `serve` target.
- **A RAM cache for conversations.** `--conversation-cache-mib 8192` parks conversations that
  lose their slot in up to 8 GiB of host RAM, so going back to one does not re-read its whole
  prompt. It fills only as conversations are parked, and it keeps 2.5 GiB of RAM free. Set it
  to 0, or remove the flag, to turn it off.
- **Sampling from the pack.** No sampling flags are set, so the pack's own defaults apply
  (`temp=1.0 top_p=0.95 top_k=20`, shown in the `[server]` line of `logs/serve.log`).

To change any of it, edit the `serve` target in the `Makefile`. The first request after a
start can be slow on Windows (Basalt issue 3356).

## Credit and licence

The hard part is [Basalt](https://github.com/jesdga95/basalt) by jesdga95 (MIT), an inference
engine built for NVIDIA Blackwell that credits NInfer's kernels. This repository is only a
Makefile around it. The model pack comes from the engine author's
[Hugging Face repository](https://huggingface.co/jesdga/Qwen4-35B-A3B-Basalt) and carries its
own licence. My wrapper is MIT — see [LICENSE](LICENSE).
