# GuildPact

A server-side only Palworld mod that lets guilds form alliances with each other. Allied guild members cannot damage each other, each other's structures, or each other's Pals. No client install required — works with crossplay (Steam, Xbox, PS5, Mac).

---

## Requirements

- Palworld dedicated server (Windows only — UE4SS does not run on Linux)
- [UE4SS v3.0.1](https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/v3.0.1)
- Palworld server version: **1.0+**

---

## Installation

> ### ⚠️ Back up your server saves BEFORE installing
>
> Installing UE4SS for the first time can cause the server to generate a new session identity on its next boot,
> which assigns **new player IDs** to all players and may load a **fresh world** instead of your existing one.
> This does NOT delete your saves — but recovering them without a backup is difficult.
>
> **Before you touch any files:**
> 1. Stop the server
> 2. Copy your entire save folder to a safe location:
>    ```
>    Pal\Saved\SaveGames\0\<your_save_folder>\   →   paste somewhere safe
>    ```
> 3. Then proceed with installation

### Step 1 — Lock your server identity (do this first)

Before installing UE4SS, set a fixed server name so the session identity never changes between restarts.

Open (or create) `Pal\Saved\Config\WindowsServer\GameUserSettings.ini` and add under `[/Script/Pal.PalGameUserSettings]`:

```ini
DedicatedServerName=YourServerNameHere
```

Also add the following to `Pal\Saved\Config\WindowsServer\PalWorldSettings.ini` under `[/Script/Pal.PalGameWorldSettings]` to enable hourly auto-backups:

```ini
BackupSaveSpanSeconds=3600
```

### Step 2 — Install UE4SS

> Skip if UE4SS is already installed on your server.

1. Download `UE4SS_v3.0.1.zip` from the [UE4SS releases page](https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/v3.0.1)
2. Extract the contents into:
   ```
   C:\palworld\Pal\Binaries\Win64\
   ```
3. Confirm `UE4SS.dll` and `UE4SS-settings.ini` now exist in that folder
4. Open `UE4SS-settings.ini` and set:
   ```ini
   bUseUObjectArrayCache = false
   ```
   > This is required for Palworld — leaving it as `true` causes crashes

### Step 3 — Install GuildPact

1. Download the latest `GuildPact.zip` from the releases page
2. Extract it into:
   ```
   C:\palworld\Pal\Binaries\Win64\ue4ss\Mods\
   ```
   The result should look like:
   ```
   C:\palworld\Pal\Binaries\Win64\ue4ss\Mods\
   └── GuildPact\
       ├── Scripts\
       │   ├── main.lua
       │   └── config.lua      ← edit this to configure the mod
       ├── data\               (auto-created on first run)
       ├── enabled.txt
       └── Info.json
   ```
3. Confirm `enabled.txt` exists inside the `GuildPact` folder (contents don't matter — it just needs to exist)

### Step 4 — Configure (optional)

Edit `GuildPact\Scripts\config.lua` to customise the mod:

| Setting | Default | Description |
|---|---|---|
| `command_prefix` | `!` | Prefix for all in-game commands. Do **not** use `/` — Palworld intercepts slash-commands as admin commands for non-admins |
| `request_timeout` | `120` | Seconds before an ally request expires |
| `max_alliances` | `0` | Max alliances per guild (`0` = unlimited) |
| `protect_structures` | `true` | Block allied players from damaging each other's buildings |
| `protect_pals` | `true` | Block allied Pals from damaging each other |
| `debug_damage_log` | `false` | Enable verbose damage logging to `UE4SS.log` (for testing only) |

### Step 5 — Restart the server

```powershell
# Stop the server, then relaunch with your usual flags
C:\palworld\PalServer.exe -publiclobby -useperfthreads -NoAsyncLoadingThread -UseMultithreadForDS
```

Confirm the mod loaded by checking the UE4SS log at:
```
C:\palworld\Pal\Binaries\Win64\UE4SS.log
```
You should see a line like:
```
[GuildPact] Loaded. 0 guild(s) with alliance data. Commands: !ally | !acceptally | !breakally | !allies
```

---

## In-Game Commands

All commands are typed in the in-game chat. **Guild leader only.**

> **Do not use `/` as the prefix.** Palworld's server intercepts all slash-commands as admin commands — non-admins receive "not an admin" and the command is blocked. The default prefix is `!`.

| Command | Description |
|---|---|
| `!ally <GuildName>` | Send an alliance request to another guild |
| `!acceptally` | Accept a pending alliance request |
| `!breakally <GuildName>` | Dissolve an existing alliance |
| `!allies` | List your guild's current allies |
| `!guildpact` | Show command help in chat |

> Guild names are **case-sensitive** and the target guild must have at least one member online for lookup to work.

### Example flow

1. Guild **Wolves** wants to ally with guild **Bears**
2. The Wolves guild leader types: `!ally Bears`
3. The Bears guild leader types: `!acceptally` within 120 seconds
4. Both guilds are now allied — neither can damage each other, their structures, or their Pals
5. Either guild leader can later type `!breakally <name>` to dissolve the alliance

---

## How It Works

- Alliance state is stored in `GuildPact\data\alliances.lua` on the server (auto-created)
- When a player deals damage to another player, the mod checks if they are in allied guilds before the damage applies
- If allied, damage is set to 0 and the attacker sees a notification in chat
- Alliances are bidirectional — if A allies B, B is automatically allied to A
- Alliance state survives server restarts
- Pending alliance requests expire after `request_timeout` seconds if not accepted

**No client install needed.** Console and PC players all benefit from alliance protection automatically.

---

## Optional: Enable In-Game Messages (RCON Bridge)

By default, GuildPact commands execute silently — alliances form and protection works, but players receive no visible confirmation in chat. This is a UE4SS 3.0.1 limitation (the mod runtime cannot send messages to clients directly).

The included **RCON Bridge** solves this. It is a small Python script that watches `UE4SS.log` for `[MSG]` lines from GuildPact and forwards them to all players via Palworld's built-in RCON `Broadcast` command. It runs alongside the server on the same machine (or any machine with network access to the server).

### Step 1 — Enable RCON on your server

Open `Pal\Saved\Config\WindowsServer\PalWorldSettings.ini` and add under `[/Script/Pal.PalGameWorldSettings]`:

```ini
RCONEnabled=True
RCONPort=25575
AdminPassword=your_strong_password_here
```

Restart the server after saving.

> `AdminPassword` is also used for in-game admin slash-commands. Choose a strong password and keep it private.

### Step 2 — Install Python

The bridge requires **Python 3.7 or newer** with no external libraries.

- Download from [python.org](https://www.python.org/downloads/)
- During install, tick **"Add Python to PATH"**
- Verify: open a Command Prompt and run `python --version`

### Step 3 — Configure the bridge

1. Navigate to `GuildPact\rcon_bridge\`
2. Copy `config.ini.example` → `config.ini`
3. Edit `config.ini`:

```ini
[rcon]
host     = 127.0.0.1          ; server IP (127.0.0.1 if bridge runs on same machine)
port     = 25575               ; must match RCONPort in PalWorldSettings.ini
password = your_strong_password_here  ; must match AdminPassword

[paths]
ue4ss_log = C:\palworld\Pal\Binaries\Win64\UE4SS.log  ; adjust to your install path
```

> `config.ini` is **gitignored** — your password will never be committed to the repository.

### Step 4 — Run the bridge

Double-click `rcon_bridge\start.bat`, or run from a terminal:

```powershell
python rcon_bridge\bridge.py
```

You should see:

```
GuildPact RCON Bridge
=====================
[Bridge] RCON target: 127.0.0.1:25575
[Bridge] Watching  : C:\palworld\Pal\Binaries\Win64\UE4SS.log
[Bridge] Log opened.
[Bridge] RCON connected.
```

Keep this window open while the server is running. When a player uses a GuildPact command, the bridge prints the message and it appears as a white on-screen notification for all players.

### Keeping the bridge running automatically

To auto-start the bridge with Windows, add a Scheduled Task:

```powershell
schtasks /create /tn "GuildPact Bridge" /tr "C:\palworld\GuildPact\rcon_bridge\start.bat" /sc onlogon /ru SYSTEM
```

Or add it to your existing server startup script.

---



Alliances are saved to:
```
C:\palworld\Pal\Binaries\Win64\ue4ss\Mods\GuildPact\data\alliances.lua
```

Server admins can manually edit this file to force or remove alliances — this is intentional. Do not edit the file while the server is running.

---

## Uninstalling

1. Stop the server
2. Delete the `GuildPact` folder from `ue4ss\Mods\`
3. (Optional) The `data\alliances.lua` file is removed with the folder above
4. Restart the server

> **Warning:** Pocketpair recommends backing up your world save before adding or removing any mods. Mods can occasionally cause save corruption if removed mid-session.

---

## Known Issues & Compatibility

- **Player ID shift on first UE4SS install** — When UE4SS is installed on a server that has never run it before, the server may generate a new session identity on its first boot. This causes all players to be assigned new IDs, so the server loads fresh character files instead of their existing ones. The old saves are not deleted. Fix: rename each player's old `.sav` and `_dps.sav` files to match their new ID (sort by file size — large = old character, tiny = new blank). Set `DedicatedServerName` in `GameUserSettings.ini` to prevent recurrence. **Always back up saves before installing.**
- **Corrupted or unreadable save files** — If your `.sav` files become corrupted or you need to inspect, convert, or repair player/world saves, use [PalworldSaveTools](https://github.com/deafdudecomputers/PalworldSaveTools). It can decode binary `.sav` files to JSON and re-encode them, making manual save editing and recovery possible.
- **UE4SS character-reset bug** — An active UE4SS regression can put players into character creation on connect even though their saves are intact. If this happens, see [this guide](https://low.ms/knowledgebase/how-can-i-add-mods-to-my-palworld-server) for the fix. It does not delete saves.
- **After Palworld patches** — Major game updates can break UE4SS hooks. If the mod stops working after an update, check the UE4SS Discord for a compatible build before reinstalling.
- **Linux servers** — UE4SS does not run on Linux dedicated servers. This mod is Windows-only.
- **No in-game message feedback (without RCON bridge)** — UE4SS 3.0.1 cannot send messages to players from server-side Lua. Every server→client text path in Palworld is an RPC, and UE4SS Lua runs without the network context required to dispatch RPCs. **Workaround:** use the included RCON Bridge (see [Enable In-Game Messages](#optional-enable-in-game-messages-rcon-bridge) above). Without the bridge, commands execute silently — alliances still form and protection is active, but players receive no visible confirmation.

---

## Compatibility With Other Mods

| Mod | Compatible | Notes |
|---|---|---|
| Offline Raid Protection | ✅ Yes | Both hook guild/damage logic but don't conflict |
| PalZones | ✅ Yes | Zone rules apply independently |
| Admin Commands | ✅ Yes | No overlap |
| PalDefender | ✅ Yes | No overlap |
| Server Performance Optimizer | ✅ Yes | No overlap |

---

## Support

Report issues in the BadgerBit Discord. Include your `UE4SS.log` (with `debug_damage_log = true` enabled) and a description of what happened.

---

## License

MIT — free to use, fork, and modify. Credit appreciated.
