# AutoMessage

<p align="center">
  <strong>Repeating chat messages for World of Warcraft 1.12 / Turtle WoW</strong><br>
  Multi-slot scheduler, auto-join channels (with CN World preset), persistent WoWTranslate LRU cache, auto-pause, and optional pfUI skin
</p>

<p align="center">
  <img src="https://img.shields.io/badge/WoW-1.12-blue" alt="WoW 1.12">
  <img src="https://img.shields.io/badge/version-2.2-green" alt="Version 2.2">
</p>

A fork of **AutoMessager V1.0** by The BOFH (Stewarta of Nordrassil). All original 1.0 slash commands remain supported. Please don't spam.

---

## Client Mods and Dependencies

| Component | Role | Notes |
|---|---|---|
| **ClassicAPI** (`v1.25.2`) | **Optional** | Enhances AFK/DND auto-pause (`IsChatAFK`/`IsChatDND`), logout & loading-screen send deferral (`IsLoggingOut`/`IsPlayerInWorld`), Battleground channel check & `{instance}` variable (`GetInstanceInfo`), `Whisper to:` Tab auto-complete (`C_AutoComplete`), clipboard copy (`CopyToClipboard`), taskbar flash (`FlashClientIcon`), C++ hyperlink stripping (`C_StringUtil.StripHyperlinks`), and real KB memory reporting (`GetAddOnMemoryUsage`). |
| **Nampower** (`v5.0.2`) | **Optional** | Enables raw UTF-8 debug trace export to `CustomData/AutoMessage_log.txt` (`/autolog export` via `WriteCustomFile`). |
| **UnitXP SP3** (`v94`) | **Optional** | Fallback taskbar flash (`UnitXP("notify", "taskbarIcon")`) when ClassicAPI is absent. |
| **CNLocale** | **Optional** | Fallback UTF-8 clipboard copy (`UnitXP("CNLocale", "copy", text)`) when ClassicAPI is absent. |
| [WoWTranslate](https://github.com/mycoursehqazsedc00-boop/WoWTranslate) 2.2+ (Hub v3) | **Optional** | Used only when a slot's translation switch is ON (`WoWTranslate_PrepareOutgoing`, `WoWTranslate_SendRaw`, `WoWTranslate_CacheSave`, plus `WoWTranslate_API.IsAvailable`, `GetRateLimitInfo`, and `GetPendingCount` for live DLL/backoff status). Without it, AutoMessage works as a plain auto-messager. |
| **pfUI** | **Optional** | Automatically applies flat 1px dark skinning to the button and configuration window when installed (`/autoskin on\|off`). |

---

## Features

| Feature | Description |
|---|---|
| 🌐 **Persistent LRU Translation Cache** | Translations from WoWTranslate are saved across `/reload` and relogs in `AutoMessageDB` (up to 60 LRU entries), deduplicated when multiple slots send the same text simultaneously, and skipped for messages without translatable words (e.g. pure item links/numbers). |
| 🇨🇳 **Quick Channel Presets + CN World** | One-click channel buttons in `/auto` for `World`, `CN World` (Chinese World chat `世界`, also via `/autochan cnworld`), `Trade`, `Guild`, `Party`, `Raid`, and `Say`, with automatic channel joining. |
| ⏸️ **Auto-Pause (Combat / Instance / AFK & DND)** | Optionally pause sending while in combat, inside an instance, or AFK/DND, plus automatic deferral during logout countdowns and loading screens. |
| 🎛️ **4 Independent Slots + Per-Slot Controls** | Each slot has its own messages, channel, interval, whisper target (with `Tab` name auto-complete), limit, translation switch, and sequential/random rotation, plus `Start/Stop All`, `Start/Stop Slot`, and `Send Once` buttons. |
| 🔗 **Shift-Click Item Links & Live Byte Counter** | Shift-click items from bags, chat, or AtlasLoot while the message box is focused to insert clickable item links; live `bytes / 255` counter warns before exceeding chat limits. |
| 👁️ **Live Translation Preview, Copy & Cache Management** | Preview the cached translation directly inside `/auto`, copy it to clipboard with one click, and inspect or clear the cache with `/autocache [status\|clear]`. |
| 🔘 **Movable Status Button** | Compact `AutoMsg` button showing `OFF`, countdown (`18s`), `ON(2)`, or `PAUSE`; Left-click toggles all slots, Right-click toggles `/auto`, Ctrl-click toggles translation. |
| ⚡ **Low Memory & Zero Idle CPU** | Lazy-created configuration window (0 UI overhead until `/auto` is opened), hoisted reusable buffers, and idle-detached `OnUpdate` frames. |
| 🧩 **Variables & Tracing** | Supports `{zone}`, `{subzone}`, `{instance}`, `{name}`, `{level}`, `{class}` expansion at send time, plus `/autodebug` and `/autolog [n\|copy\|export]`. |

---

## Usage

### Commands

| Command | Description |
|---|---|
| `/auto` | Open the configuration window |
| `/autohelp` | List all commands |
| `/autostart`, `/autostop`, `/autotoggle` | Start or stop sending (`/autostart @2` starts slot 2) |
| `/autosend [@slot]` | Send one message immediately (test/manual) |
| `/automsg [@slot] <text>` | Set message(s) separated by `;;` (`/automsg list`, `/automsg clear`) |
| `/autochan [@slot] <channel>` | `say`, `yell`, `guild`, `officer`, `party`, `raid`, `rw`, `bg`, `emote`, `w`, `de`, `rs`, `1`-`10`, `cnworld`, or any channel name |
| `/autotick [@slot] <seconds>` | Interval between messages (minimum 5s) |
| `/autochar [@slot] <name>` | Whisper target for channel `w` |
| `/autotranslate [@slot] [on\|off]` | Toggle WoWTranslate for the slot |
| `/autorandom [@slot] [on\|off]` | Toggle random message rotation |
| `/autolimit [@slot] <n>` | Stop after `n` messages (`0` = no limit) |
| `/autopause [combat\|instance\|afk] [on\|off]` | Configure auto-pause rules |
| `/autocache [status\|clear]` | View persistent translation cache stats or clear cache |
| `/autoslot [n [on\|off]]` | List, select, enable, or disable slots |
| `/autobutton [show\|hide\|reset]` | Show, hide, or reset the floating button |
| `/autoskin [on\|off]` | Toggle optional pfUI skin (requires `/reload`) |
| `/autostatus` | Show slot settings, auto-pause rules, and cache stats |
| `/autodebug`, `/autolog [n\|copy\|export]` | Toggle debug trace; view the last `n` lines, copy to clipboard, or export to `CustomData/AutoMessage_log.txt` |

---

## What Changed Compared to the Original (1.0)

| Area | Original (1.0) | This Fork (2.2) |
|---|---|---|
| Channels | Numbers `1`-`10` or fixed letters; broken `yell` | Aliases, numbers, auto-join channel names, and one-click `World` / `CN World` / `Trade` / `Guild` / `Party` / `Raid` / `Say` presets |
| Translation | None (every send re-translated by hooks) | Per-slot toggle, persistent 60-entry LRU cache across `/reload`, in-flight deduplication, no-word bypass, and live preview |
| Slots & Rotation | 1 message | 4 independent slots, `;;` multi-message rotation (sequential or random), `Send Once`, per-slot Start/Stop |
| Safety | None | Minimum 5s interval, 2s cross-slot flood gap, send limit, target availability checks, Auto-Pause (Combat / Instance / AFK) |
| UI & Performance | Static XML window, global functions | Lazy-created Lua UI, optional `pfUI` skin, `Shift-Click` item links, live byte counter, `Tab` navigation, zero idle `OnUpdate` |

Saved variables: `AutoMessageDB` (legacy 1.0 globals `am`, `ticktime`, `channame`, `charname` are migrated once and cleared).

---

## Credits

- Original **AutoMessager V1.0**: The BOFH (Stewarta of Nordrassil).
- Translation integration: [WoWTranslate](https://github.com/sanjaygbhat/wow-translate).
