-- GuildPact — Configuration
-- Edit these values, then restart the server to apply changes.
-- This file lives in: ue4ss\Mods\GuildPact\Scripts\config.lua

return {

    ---------------------------------------------------------------------------
    -- Commands
    ---------------------------------------------------------------------------

    -- Prefix for all in-game chat commands.
    -- Do NOT use "/" — Palworld's server intercepts slash-commands as admin
    -- commands and blocks them for non-admins before our hook can see them.
    -- Use "!" or "#" instead (e.g. !ally, !guildpact).
    command_prefix = "!",

    ---------------------------------------------------------------------------
    -- Alliance rules
    ---------------------------------------------------------------------------

    -- How long (seconds) an outgoing request stays open before expiring.
    request_timeout = 120,

    -- Maximum number of alliances a guild may hold at once.
    -- Set to 0 for unlimited.
    max_alliances = 0,

    -- Block allied players from damaging each other's player-built structures.
    protect_structures = true,

    -- Block allied Pals from damaging allied players and their Pals.
    -- NOTE: Pal damage hook path must be verified against a live UE4SS dump
    -- before this takes effect (see VERIFY comment in main.lua).
    protect_pals = true,

    ---------------------------------------------------------------------------
    -- Debug
    ---------------------------------------------------------------------------

    -- Enable post-hook damage logging to UE4SS.log.
    -- Useful for verifying hook paths on a test server.
    -- DISABLE on production servers — logs every damage event.
    debug_damage_log = false,

    ---------------------------------------------------------------------------
    -- Chat message templates
    -- %s = string substitution, %d = number substitution
    ---------------------------------------------------------------------------

    msg_request_sent     = "[GuildPact] Alliance request sent to %s. They have %d seconds to type !acceptally.",
    msg_request_incoming = "[GuildPact] %s wants to form an alliance. Type !acceptally to accept (expires in %d seconds).",
    msg_alliance_formed  = "[GuildPact] Alliance formed between %s and %s!",
    msg_alliance_broken  = "[GuildPact] Alliance between %s and %s has been dissolved.",
    msg_ally_blocked     = "[GuildPact] You cannot damage allies.",
    msg_no_guild         = "[GuildPact] You must be in a guild to use alliance commands.",
    msg_not_leader       = "[GuildPact] Only the guild leader can manage alliances.",
    msg_guild_not_found  = "[GuildPact] Guild not found. The name is case-sensitive and the target guild must have an online member.",
    msg_already_allied   = "[GuildPact] Your guild is already allied with %s.",
    msg_not_allied       = "[GuildPact] Your guild is not allied with %s.",
    msg_request_expired  = "[GuildPact] The alliance request expired.",
    msg_no_pending       = "[GuildPact] No pending alliance request for your guild.",
    msg_max_alliances    = "[GuildPact] Alliance limit reached (%d max). Break an existing alliance first.",
    msg_no_allies        = "[GuildPact] Your guild has no current allies.",
    msg_allies_list      = "[GuildPact] Your guild's allies: %s",
    msg_help             = "[GuildPact] Commands: !ally <Guild> | !acceptally | !breakally <Guild> | !allies",
}
