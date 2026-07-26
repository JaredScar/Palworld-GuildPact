-- GuildPact v1.0.0
-- Server-side guild alliance system for Palworld.
-- No client install required. Works with crossplay (Steam, Xbox, PS5, Mac).
--
-- Commands (in-game chat, guild leader only):
--   !ally <GuildName>        — send an alliance request
--   !acceptally              — accept a pending request
--   !breakally <GuildName>   — dissolve an existing alliance
--   !allies                  — list your current allies
--   !guildpact               — show command help
--
-- NOTE: Do NOT use "/" as the command prefix. Palworld intercepts all
-- slash-commands as admin commands; non-admins are blocked before the
-- hook fires. Use "!" or "#" instead (configurable in config.lua).
--
-- IMPORTANT — Paths marked VERIFY:
--   Several UE4SS property paths (guild ID, guild name, leader role,
--   structure/pal class names) are best-effort based on community
--   research. Confirm them against a live UE4SS header dump (Pal.hpp)
--   or the Offline Raid Protection source before deploying to production.
--   See: pwmodding.wiki and the ORP mod on CurseForge/Nexus.

local Config = require("config")

-- ============================================================
-- State
-- ============================================================

-- Persisted alliance map.
-- { [guildId:string] = { [alliedGuildId:string] = true } }
local alliances = {}

-- In-memory pending requests.
-- { [targetGuildId:string] = { fromGuildId, fromGuildName, expiresAt } }
local pending = {}

-- Alliance data file.
-- Auto-detects whether the mod lives under ue4ss\Mods\ or Mods\ directly.
-- All paths are relative to PalServer\Pal\Binaries\Win64.
local DATA_PATH = nil
local DATA_DIR  = nil
do
    local candidates = {
        "ue4ss\\Mods\\GuildPact\\data",
        "Mods\\GuildPact\\data",
        "ue4ss\\Mods\\GuildPact\\Scripts\\..\\data",
    }
    for _, dir in ipairs(candidates) do
        -- Try writing a probe file to find which path is writable
        local probe = dir .. "\\__probe__.tmp"
        os.execute('if not exist "' .. dir .. '" mkdir "' .. dir .. '" 2>nul')
        local f = io.open(probe, "w")
        if f then
            f:close()
            os.remove(probe)
            DATA_DIR  = dir
            DATA_PATH = dir .. "\\alliances.lua"
            break
        end
    end
end

local LOG = "[GuildPact] "

-- ============================================================
-- Persistence  (pure-Lua table serialisation, no libraries)
-- ============================================================

local function serializeTable(t, depth)
    depth = depth or 0
    local pad = string.rep("  ", depth)
    local lines = { "{" }
    for k, v in pairs(t) do
        local key
        if type(k) == "string" then
            key = string.format("[%q]", k)
        else
            key = string.format("[%d]", k)
        end
        local val
        if type(v) == "table" then
            val = serializeTable(v, depth + 1)
        elseif type(v) == "boolean" then
            val = tostring(v)
        elseif type(v) == "string" then
            val = string.format("%q", v)
        elseif type(v) == "number" then
            val = tostring(v)
        else
            val = "nil"
        end
        table.insert(lines, pad .. "  " .. key .. " = " .. val .. ",")
    end
    table.insert(lines, pad .. "}")
    return table.concat(lines, "\n")
end

local function saveAlliances()
    if not DATA_PATH then
        print(LOG .. "ERROR: Data path could not be determined. Alliance state will not persist.")
        return
    end
    local f = io.open(DATA_PATH, "w")
    if not f then
        print(LOG .. "ERROR: Cannot write to " .. DATA_PATH)
        return
    end
    f:write("-- GuildPact alliance data — do not edit by hand during a live server session\n")
    f:write("return " .. serializeTable(alliances) .. "\n")
    f:close()
end

local function loadAlliances()
    if not DATA_PATH then
        print(LOG .. "WARNING: Data path not found. Starting with empty alliances.")
        return
    end
    local chunk, err = loadfile(DATA_PATH)
    if not chunk then
        print(LOG .. "No existing alliance data found (" .. (err or "file missing") .. "). Starting fresh.")
        return
    end
    local ok, data = pcall(chunk)
    if not ok or type(data) ~= "table" then
        print(LOG .. "WARNING: Could not parse alliance data. Starting fresh.")
        return
    end
    alliances = data
    local n = 0
    for _ in pairs(alliances) do n = n + 1 end
    print(LOG .. "Loaded alliance data for " .. n .. " guild(s).")
end

-- ============================================================
-- Alliance logic helpers
-- ============================================================

local function areAllied(guildA, guildB)
    return alliances[guildA] ~= nil and alliances[guildA][guildB] == true
end

local function allianceCount(guildId)
    if not alliances[guildId] then return 0 end
    local n = 0
    for _ in pairs(alliances[guildId]) do n = n + 1 end
    return n
end

local function formAlliance(guildA, guildB)
    alliances[guildA] = alliances[guildA] or {}
    alliances[guildB] = alliances[guildB] or {}
    alliances[guildA][guildB] = true
    alliances[guildB][guildA] = true
    saveAlliances()
end

local function breakAlliance(guildA, guildB)
    if alliances[guildA] then alliances[guildA][guildB] = nil end
    if alliances[guildB] then alliances[guildB][guildA] = nil end
    saveAlliances()
end

-- ============================================================
-- Player / Guild helpers
--
-- VERIFY all property paths below against a live UE4SS dump:
--   1. Open UE4SS Dumpers tab → "Dump CXX Headers"
--   2. Search Pal.hpp for CharacterParameterComponent,
--      GuildId, GuildName, GuildPlayerRole
--   3. Cross-reference with Offline Raid Protection source
--      (curseforge.com/palworld/lua-code-mods/offline-raid-protection)
-- ============================================================

-- Returns the guild ID string for a PalPlayerCharacter, or nil.
local function getGuildId(playerCharacter)
    if not playerCharacter or not playerCharacter:IsValid() then return nil end
    local ok, comp = pcall(function()
        return playerCharacter.CharacterParameterComponent
    end)
    if not ok or not comp or not comp:IsValid() then return nil end
    local ok2, gid = pcall(function()
        -- VERIFY: GuildId property on CharacterParameterComponent
        return comp.GuildId:get():ToString()
    end)
    if not ok2 or not gid or gid == "" then return nil end
    -- Null GUID means no guild
    if gid == "00000000-0000-0000-0000-000000000000" then return nil end
    return gid
end

-- Returns the guild display name for a PalPlayerCharacter, or "Unknown".
local function getGuildName(playerCharacter)
    if not playerCharacter or not playerCharacter:IsValid() then return "Unknown" end
    local ok, comp = pcall(function()
        return playerCharacter.CharacterParameterComponent
    end)
    if not ok or not comp or not comp:IsValid() then return "Unknown" end
    local ok2, name = pcall(function()
        -- VERIFY: may be GuildName, GuildDisplayName, or require a
        -- FindFirstOf("PalGuildManager") lookup keyed by GuildId.
        return comp.GuildName:get():ToString()
    end)
    if ok2 and name and name ~= "" then return name end
    return "Unknown"
end

-- Returns the guild name string for a guild ID, searching online players.
local function getGuildNameById(guildId)
    if not guildId then return "Unknown" end
    local ok, chars = pcall(FindAllOf, "PalPlayerCharacter")
    if not ok or not chars then return "Unknown" end
    for _, char in ipairs(chars) do
        if char:IsValid() and getGuildId(char) == guildId then
            return getGuildName(char)
        end
    end
    return "Unknown"
end

-- Returns true if the player character is the guild leader.
local function isGuildLeader(playerCharacter)
    if not playerCharacter or not playerCharacter:IsValid() then return false end
    local ok, comp = pcall(function()
        return playerCharacter.CharacterParameterComponent
    end)
    if not ok or not comp or not comp:IsValid() then return false end
    local ok2, role = pcall(function()
        -- VERIFY: property name and enum values.
        -- Common candidates: GuildPlayerRole, GuildRank, GuildRole.
        -- In Palworld's EPalGuildPlayerRole: 0=Member, 1=SubLeader?, 2=Leader?
        -- or: 0=Leader, 1=Member — confirm from Pal.hpp.
        return comp.GuildPlayerRole:get()
    end)
    if not ok2 then return false end
    -- Treat any non-zero as "has elevated role" until confirmed.
    -- Replace with the exact leader enum value once verified.
    return (role == 1 or role == 2)
end

-- Returns the player's display name, or "Unknown".
local function getPlayerName(playerCharacter)
    if not playerCharacter or not playerCharacter:IsValid() then return "Unknown" end
    local ok, state = pcall(function() return playerCharacter:GetPlayerState() end)
    if not ok or not state or not state:IsValid() then return "Unknown" end
    local ok2, name = pcall(function()
        -- VERIFY: PlayerName property on PlayerState
        return state.PlayerName:get():ToString()
    end)
    if ok2 and name and name ~= "" then return name end
    return "Unknown"
end

-- Finds the first online PalPlayerCharacter whose guild name matches.
local function findCharInGuildByName(guildName)
    local ok, chars = pcall(FindAllOf, "PalPlayerCharacter")
    if not ok or not chars then return nil end
    for _, char in ipairs(chars) do
        if char:IsValid() and getGuildName(char) == guildName then
            return char
        end
    end
    return nil
end

-- Returns the guild ID for a guild name, or nil if not found online.
local function findGuildIdByName(guildName)
    local char = findCharInGuildByName(guildName)
    if char then return getGuildId(char) end
    return nil
end

-- ============================================================
-- Messaging
--
-- All client/multicast RPCs (BroadcastChatMessage, EnterChat_Receive,
-- ClientMessage) fail in UE4SS 3.0.1 — RPCs require a network context
-- that UE4SS Lua hooks do not have.
--
-- Working approach: UKismetSystemLibrary:ExecuteConsoleCommand with
-- Palworld's built-in "broadcast <msg>" dedicated-server command.
-- This is NOT an RPC — it runs locally, then the game mode handles
-- replication internally. Players see a white on-screen notification
-- (same style as login/logout messages).
-- ============================================================

-- Cache the KismetSystemLibrary CDO once at startup.
local g_kslib = nil
local function getKSL()
    if g_kslib and g_kslib:IsValid() then return g_kslib end
    local ok, obj = pcall(StaticFindObject, "/Script/Engine.Default__KismetSystemLibrary")
    if ok and obj and obj:IsValid() then
        g_kslib = obj
        return g_kslib
    end
    return nil
end

-- Cache a valid world context object (GameState lives for the whole session).
local g_worldCtx = nil
local function getWorldCtx()
    if g_worldCtx and g_worldCtx:IsValid() then return g_worldCtx end
    local ok, gs = pcall(FindFirstOf, "PalGameStateInGame")
    if ok and gs and gs:IsValid() then
        g_worldCtx = gs
        return g_worldCtx
    end
    return nil
end

-- Send a visible message to all players in-game.
-- Tries multiple approaches and logs each result for diagnostics.
local function broadcastAll(text)
    local kslib = getKSL()
    local world = getWorldCtx()

    -- ── Approach 1: ExecuteConsoleCommand with various Palworld command names ──
    -- Palworld's RCON uses "Broadcast <msg>"; the exec function on the GameMode
    -- may be registered under a slightly different name in the console system.
    if kslib and world then
        local candidates = {
            "Broadcast " .. text,           -- Palworld RCON canonical
            "broadcast " .. text,           -- lowercase variant
            "AdminBroadcast " .. text,      -- possible admin alias
            "ServerBroadcast " .. text,     -- possible internal name
            "say " .. text,                 -- UE4 standard
        }
        for _, cmd in ipairs(candidates) do
            local ok, err = pcall(function()
                kslib:ExecuteConsoleCommand(world, cmd, nil)
            end)
            print(LOG .. "[MSG] ExecuteConsoleCommand(\"" .. cmd:sub(1, 30) .. "\") ok=" .. tostring(ok) .. " err=" .. tostring(err))
            if ok then break end
        end
    else
        print(LOG .. "[MSG] KSL=" .. tostring(kslib) .. " world=" .. tostring(world))
    end

    -- ── Approach 2: APalGameMode direct method calls ──
    -- The RCON "Broadcast" command is an Exec UFUNCTION on the game mode.
    -- Calling it directly bypasses the console system entirely.
    local ok2, gm = pcall(FindFirstOf, "PalGameMode")
    if ok2 and gm and gm:IsValid() then
        local gmMethods = { "Broadcast", "AdminBroadcast", "ServerBroadcast", "BroadcastMessage" }
        for _, method in ipairs(gmMethods) do
            local ok3, err = pcall(function() gm[method](gm, text) end)
            print(LOG .. "[MSG] GameMode:" .. method .. " ok=" .. tostring(ok3) .. " err=" .. tostring(err))
            if ok3 then break end
        end
    else
        print(LOG .. "[MSG] PalGameMode not found: " .. tostring(ok2))
    end

    -- ── Approach 3: ExecuteConsoleCommand via a PlayerController context ──
    -- On dedicated servers, the world context of a connected PlayerController
    -- may route commands differently than the GameState context.
    if kslib then
        local ok3, ctrls = pcall(FindAllOf, "PalPlayerController")
        if ok3 and ctrls then
            for _, ctrl in ipairs(ctrls) do
                if ctrl:IsValid() then
                    local ok4, err = pcall(function()
                        kslib:ExecuteConsoleCommand(ctrl, "Broadcast " .. text, nil)
                    end)
                    print(LOG .. "[MSG] ExecuteConsoleCommand(ctrl, Broadcast) ok=" .. tostring(ok4) .. " err=" .. tostring(err))
                    break
                end
            end
        end
    end

    print(LOG .. "[MSG UNSENT] " .. text)
end

local function broadcastToGuild(_, text) broadcastAll(text) end
local function sendToPlayer(_, text)     broadcastAll(text) end

-- ============================================================
-- Command handlers
-- ============================================================

local function cmdAlly(senderChar, targetGuildName)
    local senderGuildId = getGuildId(senderChar)
    if not senderGuildId then
        sendToPlayer(senderChar, Config.msg_no_guild)
        return
    end
    if not isGuildLeader(senderChar) then
        sendToPlayer(senderChar, Config.msg_not_leader)
        return
    end

    local targetGuildId = findGuildIdByName(targetGuildName)
    if not targetGuildId then
        sendToPlayer(senderChar, Config.msg_guild_not_found)
        return
    end
    if senderGuildId == targetGuildId then
        sendToPlayer(senderChar, "[GuildPact] You cannot ally with your own guild.")
        return
    end
    if areAllied(senderGuildId, targetGuildId) then
        sendToPlayer(senderChar, string.format(Config.msg_already_allied, targetGuildName))
        return
    end
    if Config.max_alliances > 0 and allianceCount(senderGuildId) >= Config.max_alliances then
        sendToPlayer(senderChar, string.format(Config.msg_max_alliances, Config.max_alliances))
        return
    end

    pending[targetGuildId] = {
        fromGuildId   = senderGuildId,
        fromGuildName = getGuildName(senderChar),
        expiresAt     = os.time() + Config.request_timeout,
    }

    local senderGuildName = getGuildName(senderChar)
    sendToPlayer(senderChar, string.format(Config.msg_request_sent, targetGuildName, Config.request_timeout))
    broadcastToGuild(targetGuildId, string.format(Config.msg_request_incoming, senderGuildName, Config.request_timeout))
    print(LOG .. senderGuildName .. " sent alliance request to " .. targetGuildName)
end

local function cmdAcceptAlly(senderChar)
    local senderGuildId = getGuildId(senderChar)
    if not senderGuildId then
        sendToPlayer(senderChar, Config.msg_no_guild)
        return
    end
    if not isGuildLeader(senderChar) then
        sendToPlayer(senderChar, Config.msg_not_leader)
        return
    end

    local req = pending[senderGuildId]
    if not req then
        sendToPlayer(senderChar, Config.msg_no_pending)
        return
    end
    if os.time() > req.expiresAt then
        pending[senderGuildId] = nil
        sendToPlayer(senderChar, Config.msg_request_expired)
        return
    end
    if Config.max_alliances > 0 then
        if allianceCount(senderGuildId) >= Config.max_alliances then
            sendToPlayer(senderChar, string.format(Config.msg_max_alliances, Config.max_alliances))
            pending[senderGuildId] = nil
            return
        end
        if allianceCount(req.fromGuildId) >= Config.max_alliances then
            broadcastToGuild(req.fromGuildId, string.format(Config.msg_max_alliances, Config.max_alliances))
            pending[senderGuildId] = nil
            return
        end
    end

    local senderGuildName = getGuildName(senderChar)
    formAlliance(senderGuildId, req.fromGuildId)
    pending[senderGuildId] = nil

    local msg = string.format(Config.msg_alliance_formed, senderGuildName, req.fromGuildName)
    broadcastToGuild(senderGuildId, msg)
    broadcastToGuild(req.fromGuildId, msg)
    print(LOG .. msg)
end

local function cmdBreakAlly(senderChar, targetGuildName)
    local senderGuildId = getGuildId(senderChar)
    if not senderGuildId then
        sendToPlayer(senderChar, Config.msg_no_guild)
        return
    end
    if not isGuildLeader(senderChar) then
        sendToPlayer(senderChar, Config.msg_not_leader)
        return
    end

    local targetGuildId = findGuildIdByName(targetGuildName)
    if not targetGuildId then
        sendToPlayer(senderChar, Config.msg_guild_not_found)
        return
    end
    if not areAllied(senderGuildId, targetGuildId) then
        sendToPlayer(senderChar, string.format(Config.msg_not_allied, targetGuildName))
        return
    end

    local senderGuildName = getGuildName(senderChar)
    breakAlliance(senderGuildId, targetGuildId)

    local msg = string.format(Config.msg_alliance_broken, senderGuildName, targetGuildName)
    broadcastToGuild(senderGuildId, msg)
    broadcastToGuild(targetGuildId, msg)
    print(LOG .. msg)
end

local function cmdListAllies(senderChar)
    local senderGuildId = getGuildId(senderChar)
    if not senderGuildId then
        sendToPlayer(senderChar, Config.msg_no_guild)
        return
    end

    local allyMap = alliances[senderGuildId]
    if not allyMap or next(allyMap) == nil then
        sendToPlayer(senderChar, Config.msg_no_allies)
        return
    end

    local names = {}
    for guildId in pairs(allyMap) do
        table.insert(names, getGuildNameById(guildId))
    end
    table.sort(names)
    sendToPlayer(senderChar, string.format(Config.msg_allies_list, table.concat(names, ", ")))
end

-- ============================================================
-- Chat hook — command dispatch
--
-- BroadcastChatMessage is the confirmed server-side chat hook.
-- Hook path: /Script/Pal.PalGameStateInGame:BroadcastChatMessage
--
-- Sender lookup: FPalChatMessage.SenderPlayerUId (FGuid) matched
-- against APalPlayerCharacter:GetPlayerUId() — reliable across all
-- platforms (Steam, Xbox) unlike string display-name matching.
--
-- Replies: we modify the in-flight ChatMessage struct in-place
-- (m.Sender = / m.Message = ), exactly like the bool/int field
-- writes in the damage hooks. BroadcastChatMessage then sends our
-- modified message. Calling BroadcastChatMessage ourselves is not
-- possible — it is an unhookable multicast RPC in UE4SS.
-- ============================================================

local chatHookOk, chatHookErr = pcall(RegisterHook, "/Script/Pal.PalGameStateInGame:BroadcastChatMessage",
    function(self, ChatMessage)
        local ok, parsed = pcall(function()
            local m = ChatMessage:get()
            -- FGuid fields (SenderPlayerUId, ReceiverPlayerUId) are nested structs
            -- that UE4SS cannot read from hook parameters — do NOT access them.
            return {
                text   = m.Message:ToString(),
                sender = m.Sender:ToString(),
            }
        end)

        if not ok or not parsed or parsed.text == "" then return end

        local text   = parsed.text
        local prefix = Config.command_prefix

        if text:sub(1, #prefix) ~= prefix then return end

        -- Normalise for case-insensitive matching
        local lower = text:lower()
        local p     = prefix

        -- !guildpact — no character lookup needed
        if lower == p .. "guildpact" then
            broadcastAll(Config.msg_help)
        else
            -- All other commands require the sender's PalPlayerCharacter.
            -- FPalChatMessage.Sender is the in-game character NickName.
            -- We try three property paths since Steam/Xbox names differ from char names.
            local senderChar = nil
            local ok2, chars = pcall(FindAllOf, "PalPlayerCharacter")
            if ok2 and chars then
                for _, char in ipairs(chars) do
                    if char:IsValid() then
                        -- Attempt 1: PlayerState.PlayerName (may be Steam/Xbox name)
                        local okA, nameA = pcall(function()
                            local st = char:GetPlayerState()
                            return st and st:IsValid() and st.PlayerName:ToString() or ""
                        end)
                        if okA and nameA == parsed.sender then senderChar = char break end

                        -- Attempt 2: CharacterParameterComponent.IndividualParameter.NickName
                        local okB, nameB = pcall(function()
                            local comp  = char.CharacterParameterComponent
                            local param = comp and comp:IsValid() and comp.IndividualParameter
                            return param and param:IsValid() and param.NickName:ToString() or ""
                        end)
                        if okB and nameB == parsed.sender then senderChar = char break end

                        -- Attempt 3: PlayerState.NickName
                        local okC, nameC = pcall(function()
                            local st = char:GetPlayerState()
                            return st and st:IsValid() and st.NickName:ToString() or ""
                        end)
                        if okC and nameC == parsed.sender then senderChar = char break end

                        -- Debug: log all name values so we can identify the correct property
                        print(LOG .. "[DBG] char name probe | A=" .. tostring(nameA)
                            .. " B=" .. tostring(nameB) .. " C=" .. tostring(nameC)
                            .. " want=" .. parsed.sender)
                    end
                end
            end

            if not senderChar then
                print(LOG .. "WARN: Could not resolve character for sender: \"" .. parsed.sender .. "\"")
                return
            end

            if lower:sub(1, #p + 5) == p .. "ally " then
                cmdAlly(senderChar, text:sub(#p + 6))
            elseif lower == p .. "acceptally" then
                cmdAcceptAlly(senderChar)
            elseif lower:sub(1, #p + 10) == p .. "breakally " then
                cmdBreakAlly(senderChar, text:sub(#p + 11))
            elseif lower == p .. "allies" then
                cmdListAllies(senderChar)
            end
        end
    end
)
if not chatHookOk then
    print(LOG .. "ERROR: Chat command hook failed: " .. tostring(chatHookErr))
else
    print(LOG .. "Chat command hook registered.")
end

-- ============================================================
-- Damage hooks
--
-- Palworld does NOT use UE4's standard TakeDamage system.
-- The correct hooks come from the Palworld header dump (Pal.hpp):
--
--   FPalDamageInfo struct fields (confirmed):
--     AttackerGroupID (FGuid) — attacker's guild ID, always present
--     Attacker        (AActor*) — attacking actor
--     NoDamage        (bool)  — set true to suppress damage entirely
--     bAttackableToFriend (bool) — engine-side friendly-fire flag
--
--   APalPlayerState:SendDamage_ToServer — server RPC called by attacking
--     client; fires on server before damage is applied. Best PvP hook.
--
--   APalMapObject:OnDamaged — fires on server when a structure takes
--     damage. APalMapObject:GetGroupIdBelongTo() returns the owner guild.
--
-- For /Script/ paths, 2nd RegisterHook arg = PRE (before execution),
-- 3rd arg = optional POST (after execution).
-- Setting DamageInfo.NoDamage = true in PRE prevents damage application.
-- ============================================================

local function safeHook(path, preFn, postFn)
    local ok, err = pcall(RegisterHook, path, preFn, postFn)
    if ok then
        print(LOG .. "Hook registered: " .. path)
    else
        print(LOG .. "ERROR registering hook " .. path .. ": " .. tostring(err))
    end
    return ok
end

-- Helper: extract guild ID string from FPalDamageInfo.AttackerGroupID
local function attackerGuildFromInfo(info)
    local ok, gid = pcall(function()
        return info.AttackerGroupID:ToString()
    end)
    if not ok or not gid or gid == "00000000-0000-0000-0000-000000000000" then
        return nil
    end
    return gid
end

-- ── Player vs Player (and Pal vs Player) ─────────────────────────────────────
-- APalPlayerCharacter:OnDamagePlayer_Server fires server-side whenever a player
-- character receives damage. self = APalPlayerCharacter (victim).
-- FPalDamageResult.Attacker is the attacking AActor (player or pal).
-- FPalDamageResult.Damage = 0 cancels the hit.
--
-- Note: all _ToServer RPC stubs (SendDamage_ToServer, ProcessDamage_ToServer,
-- etc.) are unhookable by UE4SS — they always throw a non-string error.

local function damageResultPreHook(self, DamageResult)
    local ok, _ = pcall(function()
        local result = DamageResult:get()

        local attacker = result.Attacker
        if not attacker or not attacker:IsValid() then return end

        local victim = self:get()
        if not victim or not victim:IsValid() then return end

        local attackerGuildId = getGuildId(attacker)
        local victimGuildId   = getGuildId(victim)

        if attackerGuildId and victimGuildId and attackerGuildId ~= victimGuildId then
            if areAllied(attackerGuildId, victimGuildId) then
                result.Damage = 0
                if Config.debug_damage_log then
                    print(LOG .. "[DEBUG PvP] blocked ally damage: " .. attackerGuildId .. " -> " .. victimGuildId)
                end
            end
        end
    end)
    if not ok and Config.debug_damage_log then
        print(LOG .. "[DEBUG] damageResultPreHook error")
    end
end

safeHook("/Script/Pal.PalPlayerCharacter:OnDamagePlayer_Server", damageResultPreHook)

-- ── Player structures ─────────────────────────────────────────────────────────
-- APalMapObject:OnDamaged is the confirmed structure damage hook.
-- self = APalMapObject (the structure being hit)
-- TargetModel = UPalMapObjectModel
-- DamageInfo = FPalDamageInfo — AttackerGroupID and NoDamage are the key fields
-- APalMapObject:GetGroupIdBelongTo() returns the owning guild's FGuid.

if Config.protect_structures then
    safeHook("/Script/Pal.PalMapObject:OnDamaged",
        function(self, _TargetModel, DamageInfo)
            local ok, _ = pcall(function()
                local structure = self:get()
                if not structure or not structure:IsValid() then return end

                local ownerGuildId = nil
                local okG, gid = pcall(function()
                    return structure:GetGroupIdBelongTo():ToString()
                end)
                if okG and gid and gid ~= "00000000-0000-0000-0000-000000000000" then
                    ownerGuildId = gid
                end
                if not ownerGuildId then return end

                local info = DamageInfo:get()
                local attackerGuildId = attackerGuildFromInfo(info)
                if not attackerGuildId then return end

                if ownerGuildId ~= attackerGuildId and areAllied(ownerGuildId, attackerGuildId) then
                    info.NoDamage = true
                    if Config.debug_damage_log then
                        print(LOG .. "[DEBUG struct] blocked ally structure damage: " .. attackerGuildId .. " -> " .. ownerGuildId)
                    end
                end
            end)
            if not ok and Config.debug_damage_log then
                print(LOG .. "[DEBUG] PalMapObject:OnDamaged pre-hook error")
            end
        end,
        Config.debug_damage_log and function(self, _TargetModel, DamageInfo)
            local ok, gid = pcall(function() return DamageInfo:get().AttackerGroupID:ToString() end)
            if ok then print(LOG .. "[DEBUG struct post] attacker group=" .. tostring(gid)) end
        end or nil
    )
end

-- ── Pals ──────────────────────────────────────────────────────────────────────
-- UPalCharacterParameterComponent:OnDamage fires on every APalCharacter —
-- both players AND pals — when they take damage. This covers:
--   • player-vs-pal  (allied player attacks an allied pal)
--   • pal-vs-pal     (allied pal attacks another allied pal)
-- Player-vs-player / pal-vs-player is already handled by OnDamagePlayer_Server.
-- self = UPalCharacterParameterComponent (victim's component)
-- DamageResult.Attacker = the attacking AActor (player or pal)

if Config.protect_pals then
    safeHook("/Script/Pal.PalCharacterParameterComponent:OnDamage",
        function(self, DamageResult)
            local ok, _ = pcall(function()
                local result = DamageResult:get()

                local attacker = result.Attacker
                if not attacker or not attacker:IsValid() then return end

                -- Victim's actor is the owner of this component
                local comp = self:get()
                if not comp or not comp:IsValid() then return end
                local ok2, victim = pcall(function() return comp:GetOwner() end)
                if not ok2 or not victim or not victim:IsValid() then return end

                -- Skip if victim is a PalPlayerCharacter — OnDamagePlayer_Server handles that
                local ok3, className = pcall(function() return victim:GetClass():GetName() end)
                if ok3 and className and className:find("PlayerCharacter") then return end

                local attackerGuildId = getGuildId(attacker)
                local victimGuildId   = getGuildId(victim)

                if attackerGuildId and victimGuildId and attackerGuildId ~= victimGuildId then
                    if areAllied(attackerGuildId, victimGuildId) then
                        result.Damage = 0
                        if Config.debug_damage_log then
                            print(LOG .. "[DEBUG Pal] blocked ally pal damage: " .. attackerGuildId .. " -> " .. victimGuildId)
                        end
                    end
                end
            end)
            if not ok and Config.debug_damage_log then
                print(LOG .. "[DEBUG] PalCharacterParameterComponent:OnDamage error")
            end
        end
    )
end

-- ============================================================
-- Startup
-- ============================================================

loadAlliances()

local allyCount = 0
for _ in pairs(alliances) do allyCount = allyCount + 1 end
print(LOG .. "Loaded. " .. allyCount .. " guild(s) with alliance data. Commands: "
    .. Config.command_prefix .. "ally | "
    .. Config.command_prefix .. "acceptally | "
    .. Config.command_prefix .. "breakally | "
    .. Config.command_prefix .. "allies")
