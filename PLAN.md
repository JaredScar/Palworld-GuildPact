# GuildAlliance — Palworld Mod Development Plan

## Overview
A server-side only UE4SS + Lua mod for Palworld dedicated servers (Windows) that allows guilds to form alliances with each other. Allied guild members cannot damage each other or each other's structures in PvP. No client-side install required — crossplay safe (Steam, Xbox, PS5, Mac).

---

## Reference Mods (study these first)
Before writing any code, read the source of these two mods on CurseForge — they already solved the hardest parts:

- **Offline Raid Protection** by Mathayuss — `curseforge.com/palworld/lua-code-mods/offline-raid-protection`
  - Already hooks guild membership checks and structure damage events
  - Use this as the primary structural template

- **Player - Pals and NPC Damage Modifiers** by Mathayuss — `curseforge.com/palworld/lua-code-mods/player-pals-and-npc-damage-modifiers`
  - Shows how to intercept and override player-to-player damage return values
  - Pattern for blocking damage using `RegisterHook` return override

- **Admin Commands** by Kozejin — `curseforge.com/palworld/lua-code-mods/admin-commands`
  - Shows how to register and parse in-game chat commands server-side
  - Use this pattern for `/ally`, `/acceptally`, `/breakally` commands

---

## File Structure

```
GuildAlliance/
├── Scripts/
│   └── main.lua          # Core mod logic
├── config.lua            # Admin-configurable settings
├── data/
│   └── alliances.json    # Persistent alliance state (auto-created on first run)
├── enabled.txt           # UE4SS requires this to enable the mod
└── Info.json             # Mod metadata, declares IsServer: true
```

---

## Info.json

```json
{
  "ModName": "GuildAlliance",
  "ModVersion": "1.0.0",
  "ModDescription": "Allows guilds to form alliances. Allied players cannot damage each other. Server-side only.",
  "ModAuthors": ["Badger"],
  "IsServer": true,
  "RequiredMods": []
}
```

---

## config.lua

```lua
-- GuildAlliance config
-- Edit these values then restart the server to apply

Config = {
  -- Chat command prefix
  command_prefix = "/",

  -- How long (seconds) an alliance request stays open before expiring
  request_timeout = 120,

  -- Whether to also block allied players from damaging each other's structures
  protect_structures = true,

  -- Whether to also block allied players' Pals from damaging each other
  protect_pals = true,

  -- Message shown when an alliance request is sent
  msg_request_sent = "[GuildAlliance] Alliance request sent to %s. They have %d seconds to /acceptally.",

  -- Message shown when an alliance is accepted
  msg_alliance_formed = "[GuildAlliance] Alliance formed between %s and %s!",

  -- Message shown when an alliance is broken
  msg_alliance_broken = "[GuildAlliance] Alliance between %s and %s has been dissolved.",

  -- Message shown when a player tries to attack an ally
  msg_ally_blocked = "[GuildAlliance] You cannot damage allies.",
}
```

---

## main.lua — Full Implementation Plan

### 1. Imports and state

```lua
local json = require("json")  -- UE4SS ships with a json library
require("config")

-- In-memory state
local alliances = {}        -- { [guildId] = { [alliedGuildId] = true } }
local pending = {}          -- { [targetGuildId] = { fromGuildId, expiresAt } }

local DATA_PATH = "data/alliances.json"
```

### 2. Persistence helpers

```lua
-- Load alliances from disk on startup
local function loadAlliances()
  local f = io.open(DATA_PATH, "r")
  if f then
    local content = f:read("*a")
    f:close()
    alliances = json.decode(content) or {}
  end
end

-- Save alliances to disk whenever state changes
local function saveAlliances()
  local f = io.open(DATA_PATH, "w")
  if f then
    f:write(json.encode(alliances))
    f:close()
  end
end
```

### 3. Alliance logic helpers

```lua
-- Check if two guilds are allied
local function areAllied(guildA, guildB)
  return alliances[guildA] and alliances[guildA][guildB] == true
end

-- Form an alliance (bidirectional)
local function formAlliance(guildA, guildB)
  alliances[guildA] = alliances[guildA] or {}
  alliances[guildB] = alliances[guildB] or {}
  alliances[guildA][guildB] = true
  alliances[guildB][guildA] = true
  saveAlliances()
end

-- Break an alliance (bidirectional)
local function breakAlliance(guildA, guildB)
  if alliances[guildA] then alliances[guildA][guildB] = nil end
  if alliances[guildB] then alliances[guildB][guildA] = nil end
  saveAlliances()
end

-- Get a player's guild ID
-- NOTE: Inspect the UPalGuildManager or APalPlayerState class in UE4SS
-- to find the correct property path for guild ID. Use Offline Raid
-- Protection's source as the reference — it already resolves this.
local function getPlayerGuildId(playerState)
  -- return playerState:get_GuildId() or equivalent
  -- fill this in from Offline Raid Protection's guild lookup pattern
end
```

### 4. Damage intercept hook

This is the core of the mod. Hook the player damage function and return 0
damage if the attacker and victim are in allied guilds.

```lua
-- UE4SS hooks fire AFTER the function executes.
-- Return a new value to override the result.

-- Hook name: find the exact function path by searching UE4SS object dumps
-- for "TakeDamage" or "ReceiveDamage" on APalPlayerCharacter.
-- Offline Raid Protection's structure hook is the reference for the pattern.

RegisterHook("/Script/Pal.PalPlayerCharacter:TakeDamage",
  function(self, DamageAmount, DamageEvent, EventInstigator, DamageCauser)

    -- Get the victim's guild
    local victimState = self:GetPlayerState()
    local victimGuild = getPlayerGuildId(victimState)

    -- Get the attacker's guild (EventInstigator is the controller)
    local attackerState = EventInstigator and EventInstigator:GetPlayerState()
    local attackerGuild = attackerState and getPlayerGuildId(attackerState)

    -- If both are in guilds and they're allied, block the damage
    if victimGuild and attackerGuild and victimGuild ~= attackerGuild then
      if areAllied(victimGuild, attackerGuild) then
        -- Notify attacker
        sendMessageToPlayer(EventInstigator, Config.msg_ally_blocked)
        return 0  -- Override: deal 0 damage
      end
    end

    -- Otherwise let the original damage value through
    return DamageAmount
  end
)

-- If Config.protect_structures is true, add a second hook for
-- structure damage using the same pattern from Offline Raid Protection.
-- If Config.protect_pals is true, add a third hook for Pal damage
-- using the pattern from Player - Pals and NPC Damage Modifiers.
```

### 5. Chat command handler

```lua
-- Hook the chat message function to intercept commands
-- Pattern from Admin Commands mod by Kozejin

RegisterHook("/Script/Pal.PalChatSubsystem:SendMessageToAll",
  function(self, Message, SenderController)

    local text = Message:ToString()
    local prefix = Config.command_prefix

    -- /ally <guildname>  — send an alliance request
    if text:sub(1, #prefix + 4) == prefix .. "ally " then
      local targetName = text:sub(#prefix + 6)
      handleAllyRequest(SenderController, targetName)
      return  -- suppress the chat message

    -- /acceptally  — accept a pending alliance request
    elseif text == prefix .. "acceptally" then
      handleAcceptAlly(SenderController)
      return

    -- /breakally <guildname>  — dissolve an existing alliance
    elseif text:sub(1, #prefix + 9) == prefix .. "breakally " then
      local targetName = text:sub(#prefix + 11)
      handleBreakAlly(SenderController, targetName)
      return

    -- /allies  — list current alliances for the player's guild
    elseif text == prefix .. "allies" then
      handleListAllies(SenderController)
      return
    end
  end
)
```

### 6. Command handlers

```lua
local function handleAllyRequest(senderController, targetGuildName)
  local senderGuild = getPlayerGuildId(senderController:GetPlayerState())
  local targetGuildId = findGuildIdByName(targetGuildName)  -- search online players

  if not senderGuild or not targetGuildId then
    sendMessageToPlayer(senderController, "[GuildAlliance] Guild not found.")
    return
  end

  if areAllied(senderGuild, targetGuildId) then
    sendMessageToPlayer(senderController, "[GuildAlliance] Already allied with " .. targetGuildName)
    return
  end

  -- Store pending request with expiry
  pending[targetGuildId] = {
    fromGuildId = senderGuild,
    expiresAt = os.time() + Config.request_timeout
  }

  -- Notify sender and broadcast to target guild members online
  local msg = string.format(Config.msg_request_sent, targetGuildName, Config.request_timeout)
  sendMessageToPlayer(senderController, msg)
  broadcastToGuild(targetGuildId, "[GuildAlliance] " .. getGuildName(senderGuild) .. " wants to ally. Type /acceptally to accept.")
end

local function handleAcceptAlly(senderController)
  local senderGuild = getPlayerGuildId(senderController:GetPlayerState())
  local req = pending[senderGuild]

  if not req then
    sendMessageToPlayer(senderController, "[GuildAlliance] No pending alliance request.")
    return
  end

  if os.time() > req.expiresAt then
    pending[senderGuild] = nil
    sendMessageToPlayer(senderController, "[GuildAlliance] Request expired.")
    return
  end

  formAlliance(senderGuild, req.fromGuildId)
  pending[senderGuild] = nil

  local msg = string.format(Config.msg_alliance_formed, getGuildName(senderGuild), getGuildName(req.fromGuildId))
  broadcastToGuild(senderGuild, msg)
  broadcastToGuild(req.fromGuildId, msg)
end

local function handleBreakAlly(senderController, targetGuildName)
  local senderGuild = getPlayerGuildId(senderController:GetPlayerState())
  local targetGuildId = findGuildIdByName(targetGuildName)

  if not senderGuild or not targetGuildId then
    sendMessageToPlayer(senderController, "[GuildAlliance] Guild not found.")
    return
  end

  if not areAllied(senderGuild, targetGuildId) then
    sendMessageToPlayer(senderController, "[GuildAlliance] Not allied with " .. targetGuildName)
    return
  end

  breakAlliance(senderGuild, targetGuildId)

  local msg = string.format(Config.msg_alliance_broken, getGuildName(senderGuild), targetGuildName)
  broadcastToGuild(senderGuild, msg)
  broadcastToGuild(targetGuildId, msg)
end

local function handleListAllies(senderController)
  local senderGuild = getPlayerGuildId(senderController:GetPlayerState())
  if not senderGuild or not alliances[senderGuild] then
    sendMessageToPlayer(senderController, "[GuildAlliance] Your guild has no allies.")
    return
  end

  local names = {}
  for guildId, _ in pairs(alliances[senderGuild]) do
    table.insert(names, getGuildName(guildId))
  end

  sendMessageToPlayer(senderController, "[GuildAlliance] Allies: " .. table.concat(names, ", "))
end
```

### 7. Utility helpers to implement

These need to be filled in by inspecting UE4SS object paths — use the
Offline Raid Protection source as reference for all guild-related lookups:

```lua
-- Send a chat message to a single player controller
local function sendMessageToPlayer(controller, message) end

-- Send a chat message to all online members of a guild
local function broadcastToGuild(guildId, message) end

-- Find a guild ID by its display name (search online players' states)
local function findGuildIdByName(name) end

-- Get a guild's display name from its ID
local function getGuildName(guildId) end
```

### 8. Startup

```lua
-- Run on mod load
loadAlliances()
print("[GuildAlliance] Loaded. " .. #alliances .. " alliances active.")
```

---

## Key UE4SS References
- Hook docs: `pwmodding.wiki/docs/developers/ue4ss-modding/lua-mods/hooking-functions`
- Function overview: `pwmodding.wiki/docs/developers/ue4ss-modding/lua-mods/ue4ss-functions`
- UE4SS Lua API examples: `docs.ue4ss.com/lua-api/examples.html`
- Guild/damage hook paths: reverse-engineer from Offline Raid Protection source

---

## Known Risks
- The exact UE4SS hook path for player damage (`PalPlayerCharacter:TakeDamage`) needs
  verification against a live UE4SS object dump — the name above is the most likely
  candidate but must be confirmed
- Major Palworld patches (like 1.0) break UE4SS hooks until the loader is updated —
  pin the UE4SS version in your README and re-test after every patch
- The UE4SS character-reset bug is currently active — document the workaround
  in your README (see: low.ms/knowledgebase/how-can-i-add-mods-to-my-palworld-server)
- `alliances.json` could be manually edited by server admins to force alliances
  without in-game consent — document this as intended admin behaviour

---

## Testing Checklist
- [ ] Two guilds can send/accept an alliance request
- [ ] Allied players cannot damage each other in open world
- [ ] Allied players cannot damage each other's structures (if protect_structures = true)
- [ ] Allied players' Pals cannot damage each other (if protect_pals = true)
- [ ] Non-allied players can still damage each other normally
- [ ] /breakally dissolves the alliance in both directions
- [ ] /allies lists current alliances correctly
- [ ] Requests expire after Config.request_timeout seconds
- [ ] Alliance state persists across server restarts (check alliances.json)
- [ ] Console players (Xbox/PS5) can connect and benefit from alliance protection
- [ ] No client install required for any platform
