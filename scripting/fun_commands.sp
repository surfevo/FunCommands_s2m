/**
 * vim: set ts=4 sw=4 tw=99 noet:
 * =============================================================================
 * FunCommands_s2m
 * Copyright (C) 2026 Michal "Slynx (˙·٠● S l y n x ●٠·˙)" Přikryl.
 * =============================================================================
 *
 * This program is free software; you can redistribute it and/or modify it under
 * the terms of the GNU General Public License, version 3.0, as published by the
 * Free Software Foundation.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT
 * ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more
 * details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program.  If not, see <http://www.gnu.org/licenses/>.
 *
 * As a special exception, Michal "Slynx (˙·٠● S l y n x ●٠·˙)" Přikryl gives
 * you permission to link the code of this program (as well as its derivative
 * works) to "Counter-Strike 2," "Source 2," "Steam," and any Game MODs or
 * server software running on software by Valve Corporation. You must obey the
 * GNU General Public License in all respects for all other code used.
 *
 * Additionally, this exception applies to all derivative works unless
 * otherwise stated in LICENSE.txt.
 *
 * Authors:
 *   - Michal "Slynx (˙·٠● S l y n x ●٠·˙)" Přikryl
 *
 * Project: FunCommands_s2m
 */

/*
 * Fun commands on Source2Mod, in SourcePawn: what SourceMod's funcommands
 * does, as far as CS2 lets a server do it.
 *
 *   beacon <target>              -> a beep (and a particle) every second
 *   freeze <target> [seconds]    -> cannot move; 0 thaws
 *   burn <target> [seconds]      -> damage every second; 0 puts it out
 *   timebomb <target>            -> counts down, then explodes: the
 *   firebomb <target>               target dies (time), or everybody in
 *   freezebomb <target>             range burns (fire) or freezes (freeze)
 *   gravity <target> [scale]     -> 1.0 is normal
 *   blind <target> [0-255]       -> 0 gives the sight back
 *   sm_noclip <target>              -> fly through walls, on and off
 *
 * The toggles (beacon, the bombs, noclip) switch for each target. Timed
 * effects end at death and at the start of a round; one timer a second
 * drives them all. Sounds and particles are CS2's own and can be changed in
 * the config. Permissions: admin.fun, and admin.noclip for noclip.
 */

#include <source2mod/api>
#undef REQUIRE_PLUGIN
#include <customhudmanager>
#define REQUIRE_PLUGIN

// Generated from plugin-metadata.json by tools/version_gen.py.
#include "version_gen"

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo =
{
	name = PLUGIN_DISPLAY_NAME,
	author = PLUGIN_AUTHOR,
	description = PLUGIN_DESCRIPTION,
	version = PLUGIN_FULL_VERSION,
	url = PLUGIN_URL
};

#define MAX_PLAYERS 64
#define MAX_NAME_LENGTH 128

#define PERM_FUN    "admin.fun"
#define PERM_NOCLIP "admin.noclip"

enum BombType
{
	Bomb_None = 0,
	Bomb_Time,
	Bomb_Fire,
	Bomb_Freeze
};

enum FunAction
{
	Fun_Beacon = 0,
	Fun_Freeze,
	Fun_Burn,
	Fun_TimeBomb,
	Fun_FireBomb,
	Fun_FreezeBomb,
	Fun_Gravity,
	Fun_Blind,
	Fun_Noclip
};

/* ============================================================================
 *   Config (configs/fun_commands/config.json)
 * ========================================================================== */

enum struct Settings
{
	char beaconSound[64];
	char beaconParticle[PLATFORM_MAX_PATH];

	int freezeSeconds;

	int burnSeconds;
	int burnDamage;
	char burnParticle[PLATFORM_MAX_PATH];

	int bombTicks;
	float bombRadius;
	int bombDamage;
	char bombSound[64];
	char bombParticle[PLATFORM_MAX_PATH];

	bool activityEnabled;
	bool activityNames;
	bool hudEnabled;        // master toggle for CustomhudManager integration
	bool hudMenu;           // use Panorama HUD for !fun / !funmenu (false: CenterHtmlMenu)
	bool hudToasts;         // show fun command activity via Panorama toasts
	bool hudOverlays;       // show freeze/burn screen overlays
	bool hudBombTimer;      // show live bomb countdown timer/number
}

Settings g_Settings;

/* ============================================================================
 *   State, per slot; g_User says whose it is (a slot changes hands). It holds
 *   the user id + 1, so 0 is "nobody": user id 0 is a player like any other
 *   (the first one on the server).
 * ========================================================================== */

int g_User[MAX_PLAYERS];
float g_FreezeUntil[MAX_PLAYERS];   // engine time; 0 for none
bool g_Beacon[MAX_PLAYERS];
float g_BurnUntil[MAX_PLAYERS];
BombType g_Bomb[MAX_PLAYERS];
int g_BombTicks[MAX_PLAYERS];

bool g_HudLoaded;
CustomHudMenu g_FunHudMenu[MAX_PLAYERS];
FunAction g_FunMenuAction[MAX_PLAYERS];

public void OnPluginStart()
{
	Source2ModTranslations.LoadPhraseFile("common.phrases");
	Source2ModTranslations.LoadPhraseFile("fun_commands.phrases");

	RegisterConfig();

	RegisterFunCommand("beacon", Cmd_Beacon, PERM_FUN);
	RegisterFunCommand("freeze", Cmd_Freeze, PERM_FUN);
	RegisterFunCommand("burn", Cmd_Burn, PERM_FUN);
	RegisterFunCommand("timebomb", Cmd_TimeBomb, PERM_FUN);
	RegisterFunCommand("firebomb", Cmd_FireBomb, PERM_FUN);
	RegisterFunCommand("freezebomb", Cmd_FreezeBomb, PERM_FUN);
	RegisterFunCommand("gravity", Cmd_Gravity, PERM_FUN);
	RegisterFunCommand("blind", Cmd_Blind, PERM_FUN);
	RegisterFunCommand("noclip", Cmd_Noclip, PERM_NOCLIP);
	RegisterFunCommand("fun", Cmd_FunMenu, PERM_FUN);
	RegisterFunCommand("funmenu", Cmd_FunMenu, PERM_FUN);

	Source2ModEvents.HookGameEvent("player_death", OnPlayerDeath, true);
	Source2ModEvents.HookGameEvent("round_start", OnRoundStart, true);
	Source2ModHooks.Hook(HookPoint_ClientDisconnect, OnClientDisconnect, true);

	Source2ModScheduler.AddTimer(1.0, Timer_Tick, 0, TIMER_FLAG_REPEAT);
	g_HudLoaded = Source2ModNatives.LibraryExists("CustomHud");
	Source2ModApi.Log("[FunCommands] Loaded (CustomHud library=%s, hud=%s, menu=%s, overlays=%s, bombTimer=%s)", g_HudLoaded ? "present" : "absent", g_Settings.hudEnabled ? "enabled" : "disabled", g_Settings.hudMenu ? "panorama" : "html", g_Settings.hudOverlays ? "on" : "off", g_Settings.hudBombTimer ? "on" : "off");
}

public void OnPluginEnd()
{
	for (int i = 0; i < MAX_PLAYERS; i++)
		CloseFunHudMenu(i);
}

public void OnLibraryAdded(const char[] name)
{
	if (Source2ModUtils.Equal(name, "CustomHud"))
	{
		g_HudLoaded = true;
		Source2ModApi.Log("[FunCommands] CustomHud library detected; Panorama fun menu/overlays/timer active");
	}
}

public void OnLibraryRemoved(const char[] name)
{
	if (Source2ModUtils.Equal(name, "CustomHud"))
	{
		g_HudLoaded = false;
		for (int i = 0; i < MAX_PLAYERS; i++)
			g_FunHudMenu[i] = null;
		Source2ModApi.Log("[FunCommands] CustomHud library removed; falling back to CenterHtmlMenu");
	}
}

bool HasHud()
{
	return g_Settings.hudEnabled && g_HudLoaded && CustomHud.IsAvailable();
}

void CloseFunHudMenu(int slot)
{
	if (slot >= 0 && slot < MAX_PLAYERS && g_FunHudMenu[slot] != null)
	{
		delete g_FunHudMenu[slot];
		g_FunHudMenu[slot] = null;
	}
}

void HideBombTimerAll()
{
	if (!HasHud())
		return;
	for (int i = 0; i < MaxClients && i < MAX_PLAYERS; i++)
	{
		CCSPlayerController p = Player(i);
		if (p != NULL_ENTITY && !p.IsBot())
			CustomHud.HideTimer(CPlayerSlot(i));
	}
}

// The bare name, as Source2Mod plugins name their commands ("kick", "!kick").
// A name the engine (or another plugin) already has is registered as
// sm_<name> instead: on the console that full name, in chat "!<name>" all the
// same -- the core takes a chat command without its sm_ prefix (an older core
// needs "!sm_<name>"). Registering the taken bare name would listen on the
// engine's own command (its "exec" of every cfg, "+map" at the start). A
// name of ours from before a hot reload is ours, not taken.
void RegisterFunCommand(const char[] name, Source2ModChatHandler handler, const char[] permission)
{
	if (Source2ModCommands.Exists(name, true) && !IsOwnCommand(name))
	{
		char prefixed[64];
		Source2ModApi.Format(prefixed, sizeof(prefixed), "sm_%s", name);
		Source2ModCommands.RegisterConCommand(prefixed, handler, permission);
	}
	else
		Source2ModCommands.RegisterConCommand(name, handler, permission);
}

// Ours from before a hot reload: the core keeps the ConCommand and hands it
// back; its help text says so ("Registered command: <name>").
bool IsOwnCommand(const char[] name)
{
	char help[128], expected[128];
	int flags[2];
	if (!Source2ModCommands.GetInfo(name, help, sizeof(help), flags))
		return false;
	Source2ModApi.Format(expected, sizeof(expected), "Registered command: %s", name);
	return Source2ModUtils.Equal(help, expected);
}

void RegisterConfig()
{
	Source2ModConfigDefaults defaults = new Source2ModConfigDefaults();
	defaults.AddString("/Beacon/Sound", "UI.PlayerPingUrgent", "The sound event a beacon plays every second (\"\" for none)");
	defaults.AddString("/Beacon/Particle", "particles/ambient_fx/aircraft_navred.vpcf", "The particle a beacon shows every second (\"\" for none)");
	defaults.AddInt("/Freeze/Seconds", 10, "How long freeze freezes without a time, and a freeze bomb");
	defaults.AddInt("/Burn/Seconds", 20, "How long burn burns without a time, and a fire bomb");
	defaults.AddInt("/Burn/DamagePerSecond", 5, "What burning takes each second");
	defaults.AddString("/Burn/Particle", "particles/explosions_fx/explosion_basic.vpcf", "The particle on a burning player every second (\"\" for none)");
	defaults.AddInt("/Bomb/Ticks", 10, "Seconds a bomb counts down");
	defaults.AddFloat("/Bomb/Radius", 600.0, "Units around the target an explosion reaches");
	defaults.AddInt("/Bomb/Damage", 220, "Damage of a time bomb at its center, less with distance (the target always dies)");
	defaults.AddString("/Bomb/Sound", "UI.PlayerPing", "The sound event of each countdown tick (\"\" for none)");
	defaults.AddString("/Bomb/Particle", "particles/explosions_fx/explosion_basic.vpcf", "The particle of the explosion");
	defaults.AddBool("/Activity/Enabled", true, "Tell everybody in chat what an admin did");
	defaults.AddBool("/Activity/ShowNames", true, "Name the admin in it (false: \"ADMIN\")");
	defaults.AddBool("/Hud/Enabled", true, "Enable optional CustomhudManager integration");
	defaults.AddBool("/Hud/Menu", true, "Use Panorama HUD for !fun / !funmenu (false: CenterHtmlMenu)");
	defaults.AddBool("/Hud/Toasts", true, "Show fun command activity as Panorama toast cards");
	defaults.AddBool("/Hud/Overlays", true, "Show freeze and burn full-screen Panorama overlays");
	defaults.AddBool("/Hud/BombTimer", true, "Show live Panorama bomb countdown timer");

	// The handle lives as long as the plugin; OnConfig gets it on every reload.
	defaults.Register("config", OnConfig);
	delete defaults;
}

public void OnConfig(Source2ModConfig config, ConfigChange reason)
{
	CfgString(config, "/Beacon/Sound", g_Settings.beaconSound, sizeof(g_Settings.beaconSound), "UI.PlayerPingUrgent");
	CfgString(config, "/Beacon/Particle", g_Settings.beaconParticle, sizeof(g_Settings.beaconParticle), "");
	g_Settings.freezeSeconds = Clamp(CfgInt(config, "/Freeze/Seconds", 10), 1, 3600);
	g_Settings.burnSeconds = Clamp(CfgInt(config, "/Burn/Seconds", 20), 1, 3600);
	g_Settings.burnDamage = Clamp(CfgInt(config, "/Burn/DamagePerSecond", 5), 0, 1000);
	CfgString(config, "/Burn/Particle", g_Settings.burnParticle, sizeof(g_Settings.burnParticle), "");
	g_Settings.bombTicks = Clamp(CfgInt(config, "/Bomb/Ticks", 10), 1, 120);
	ISource2ModJSONValue radius = config.Find("/Bomb/Radius");
	g_Settings.bombRadius = radius != null ? radius.AsFloat(600.0) : 600.0;
	g_Settings.bombDamage = Clamp(CfgInt(config, "/Bomb/Damage", 220), 0, 10000);
	CfgString(config, "/Bomb/Sound", g_Settings.bombSound, sizeof(g_Settings.bombSound), "UI.PlayerPing");
	CfgString(config, "/Bomb/Particle", g_Settings.bombParticle, sizeof(g_Settings.bombParticle), "");
	g_Settings.activityEnabled = CfgBool(config, "/Activity/Enabled", true);
	g_Settings.activityNames = CfgBool(config, "/Activity/ShowNames", true);
	g_Settings.hudEnabled = CfgBool(config, "/Hud/Enabled", true);
	g_Settings.hudMenu = CfgBool(config, "/Hud/Menu", true);
	g_Settings.hudToasts = CfgBool(config, "/Hud/Toasts", true);
	g_Settings.hudOverlays = CfgBool(config, "/Hud/Overlays", true);
	g_Settings.hudBombTimer = CfgBool(config, "/Hud/BombTimer", true);
}

void CfgString(Source2ModConfig config, const char[] pointer, char[] buffer, int maxlen, const char[] def)
{
	ISource2ModJSONValue value = config.Find(pointer);
	if (value != null)
		value.AsString(buffer, maxlen, def);
	else
		Source2ModUtils.Copy(buffer, maxlen, def);
}

int CfgInt(Source2ModConfig config, const char[] pointer, int def)
{
	ISource2ModJSONValue value = config.Find(pointer);
	return value != null ? value.AsInt(def) : def;
}

bool CfgBool(Source2ModConfig config, const char[] pointer, bool def)
{
	ISource2ModJSONValue value = config.Find(pointer);
	return value != null ? value.AsBool(def) : def;
}

int Clamp(int value, int lo, int hi)
{
	return value < lo ? lo : (value > hi ? hi : value);
}

/* ============================================================================
 *   Players
 * ========================================================================== */

CCSPlayerController Player(int slot)
{
	if (slot < 0 || slot >= MAX_PLAYERS)
		return view_as<CCSPlayerController>(NULL_ENTITY);
	return CCSPlayerController.FromSlot(CPlayerSlot(slot));
}

// The alive pawn of the player in `slot`, or NULL_ENTITY.
CCSPlayerPawn AlivePawn(int slot)
{
	CCSPlayerController player = Player(slot);
	if (player == NULL_ENTITY)
		return view_as<CCSPlayerPawn>(NULL_ENTITY);
	CCSPlayerPawn pawn = player.GetPlayerPawn();
	if (pawn == NULL_ENTITY || !pawn.IsAlive())
		return view_as<CCSPlayerPawn>(NULL_ENTITY);
	return pawn;
}

// The slot's state is this player's: a different user id clears it first.
void Own(int slot)
{
	int key = Source2ModClients.GetUserId(CPlayerSlot(slot)) + 1;
	if (g_User[slot] != key)
	{
		ClearSlot(slot, false);
		g_User[slot] = key;
	}
}

// Everything timed ends. thaw: the pawn is still there and was frozen by us.
void ClearSlot(int slot, bool thaw)
{
	bool hadOverlay = (g_FreezeUntil[slot] != 0.0 || g_BurnUntil[slot] != 0.0);
	bool hadBomb = (g_Bomb[slot] != Bomb_None);
	if (thaw && g_FreezeUntil[slot] != 0.0)
		SetFrozen(slot, false);
	g_FreezeUntil[slot] = 0.0;
	g_Beacon[slot] = false;
	g_BurnUntil[slot] = 0.0;
	g_Bomb[slot] = Bomb_None;
	g_BombTicks[slot] = 0;
	if ((hadOverlay || hadBomb) && HasHud())
	{
		if (hadOverlay && Player(slot) != NULL_ENTITY && !Player(slot).IsBot())
			CustomHud.HideOverlay(CPlayerSlot(slot));
		if (hadBomb)
			HideBombTimerAll();
	}
}

void SetFrozen(int slot, bool frozen)
{
	CCSPlayerPawn pawn = AlivePawn(slot);
	if (pawn != NULL_ENTITY)
		pawn.SetMoveType(frozen ? MOVETYPE_NONE : MOVETYPE_WALK);
}

// Real damage through the game (armor, the kill feed, a death that counts),
// from `attacker` -- the victim themselves when nobody else did it: the
// game's TakeDamage wants an attacker with a pawn.
void Hurt(int slot, int attacker, int damage, int damageType)
{
	if (AlivePawn(slot) == NULL_ENTITY || damage <= 0)
		return;
	CCSPlayerController from = Player(attacker);
	if (from == NULL_ENTITY || from.GetPlayerPawn() == NULL_ENTITY)
		from = Player(slot);
	Player(slot).TakeDamage(from, damage, damageType);
}

void Particle(CCSPlayerPawn pawn, const char[] particle)
{
	if (particle[0] != '\0')
		pawn.DispatchParticleEffect(particle);
}

void Sound(CCSPlayerPawn pawn, const char[] sound)
{
	if (sound[0] != '\0')
		Source2ModSounds.EmitSoundFromEntity(pawn, sound);
}

/* ============================================================================
 *   Effects
 * ========================================================================== */

void Freeze(int slot, int seconds)
{
	Own(slot);
	if (seconds <= 0)
	{
		if (g_FreezeUntil[slot] != 0.0)
			SetFrozen(slot, false);
		g_FreezeUntil[slot] = 0.0;
		if (HasHud() && Player(slot) != NULL_ENTITY && !Player(slot).IsBot())
			CustomHud.HideOverlay(CPlayerSlot(slot));
		return;
	}
	g_FreezeUntil[slot] = Source2ModEngine.GetEngineTime() + float(seconds);
	SetFrozen(slot, true);
	if (HasHud() && g_Settings.hudOverlays && Player(slot) != NULL_ENTITY && !Player(slot).IsBot())
		CustomHud.ShowOverlay(CPlayerSlot(slot), HudOverlay_Freeze, "FROZEN", float(seconds));
}

void Burn(int slot, int seconds)
{
	Own(slot);
	g_BurnUntil[slot] = seconds <= 0 ? 0.0 : Source2ModEngine.GetEngineTime() + float(seconds);
	if (HasHud() && Player(slot) != NULL_ENTITY && !Player(slot).IsBot())
	{
		if (seconds <= 0)
			CustomHud.HideOverlay(CPlayerSlot(slot));
		else if (g_Settings.hudOverlays)
			CustomHud.ShowOverlay(CPlayerSlot(slot), HudOverlay_Burn, "BURNING", float(seconds));
	}
}

// The engine flashes the player: full white for as long as it lasts.
void Blind(int slot, int amount)
{
	CCSPlayerPawn pawn = AlivePawn(slot);
	if (pawn == NULL_ENTITY)
		return;
	if (amount <= 0)
	{
		pawn.m_flFlashMaxAlpha = 0.0;
		pawn.m_flFlashDuration = 0.0;
		return;
	}
	pawn.m_flFlashMaxAlpha = float(amount > 255 ? 255 : amount);
	pawn.m_flFlashDuration = 99999.0;
}

/* ============================================================================
 *   The timer: once a second for everybody with something running
 * ========================================================================== */

public void Timer_Tick(any data)
{
	float now = Source2ModEngine.GetEngineTime();
	for (int slot = 0; slot < MaxClients && slot < MAX_PLAYERS; slot++)
	{
		if (g_User[slot] == 0)
			continue;
		CCSPlayerPawn pawn = AlivePawn(slot);
		if (pawn == NULL_ENTITY || Source2ModClients.GetUserId(CPlayerSlot(slot)) + 1 != g_User[slot])
		{
			ClearSlot(slot, false);
			continue;
		}

		if (g_FreezeUntil[slot] != 0.0 && now >= g_FreezeUntil[slot])
		{
			g_FreezeUntil[slot] = 0.0;
			SetFrozen(slot, false);
		}

		if (g_Beacon[slot])
		{
			Sound(pawn, g_Settings.beaconSound);
			Particle(pawn, g_Settings.beaconParticle);
		}

		if (g_BurnUntil[slot] != 0.0)
		{
			if (now >= g_BurnUntil[slot])
				g_BurnUntil[slot] = 0.0;
			else
			{
				Particle(pawn, g_Settings.burnParticle);
				Hurt(slot, slot, g_Settings.burnDamage, DMG_BURN);
				if (AlivePawn(slot) == NULL_ENTITY)
					continue;
			}
		}

		if (g_Bomb[slot] != Bomb_None)
			BombTick(slot, pawn);
	}
}

void BombTick(int slot, CCSPlayerPawn pawn)
{
	if (--g_BombTicks[slot] > 0)
	{
		Sound(pawn, g_Settings.bombSound);
		char name[MAX_NAME_LENGTH], text[256];
		Player(slot).GetPlayerName(name, sizeof(name));
		if (HasHud() && g_Settings.hudBombTimer)
		{
			char tag[24], numStr[16];
			HudColor color = HudColor_Red;
			if (g_Bomb[slot] == Bomb_Fire) { Source2ModUtils.Copy(tag, sizeof(tag), "FIRE BOMB"); color = HudColor_Orange; }
			else if (g_Bomb[slot] == Bomb_Freeze) { Source2ModUtils.Copy(tag, sizeof(tag), "FREEZE BOMB"); color = HudColor_Cyan; }
			else { Source2ModUtils.Copy(tag, sizeof(tag), "TIME BOMB"); color = HudColor_Red; }
			Source2ModApi.Format(numStr, sizeof(numStr), "%d", g_BombTicks[slot]);
			for (int i = 0; i < MaxClients && i < MAX_PLAYERS; i++)
			{
				CCSPlayerController reader = Player(i);
				if (reader == NULL_ENTITY || reader.IsBot())
					continue;
				CustomHud.ShowTimer(CPlayerSlot(i), tag, numStr, name, color);
			}
			if (!Player(slot).IsBot())
				CustomHud.ShowCountdown(CPlayerSlot(slot), numStr, 1.0, color);
		}
		else
		{
			for (int i = 0; i < MaxClients && i < MAX_PLAYERS; i++)
			{
				CCSPlayerController reader = Player(i);
				if (reader == NULL_ENTITY || reader.IsBot())
					continue;
				Source2ModTranslations.FormatPhrase(text, sizeof(text), CPlayerSlot(i), "Bomb Countdown", name, g_BombTicks[slot]);
				reader.PrintToCenter(text);
			}
		}
		return;
	}

	BombType type = g_Bomb[slot];
	g_Bomb[slot] = Bomb_None;
	HideBombTimerAll();
	Detonate(slot, pawn, type);
}

// Everybody alive within the radius: a time bomb hurts them by distance (and
// kills its carrier), a fire bomb sets them on fire, a freeze bomb freezes.
void Detonate(int slot, CCSPlayerPawn pawn, BombType type)
{
	float center[3], other[3];
	pawn.GetAbsOrigin(center);
	Particle(pawn, g_Settings.bombParticle);

	for (int i = 0; i < MaxClients && i < MAX_PLAYERS; i++)
	{
		CCSPlayerPawn victim = AlivePawn(i);
		if (victim == NULL_ENTITY)
			continue;
		victim.GetAbsOrigin(other);
		float distance = Source2ModMath.VectorDistance(center, other);
		if (distance > g_Settings.bombRadius)
			continue;

		switch (type)
		{
			case Bomb_Time:
			{
				// The carrier's explosion: theirs is the kill.
				if (i != slot)
					Hurt(i, slot, RoundToZeroInt(float(g_Settings.bombDamage) * (1.0 - distance / g_Settings.bombRadius)), DMG_BLAST);
			}
			case Bomb_Fire: Burn(i, g_Settings.burnSeconds);
			case Bomb_Freeze: Freeze(i, g_Settings.freezeSeconds);
		}
	}
	// The carrier always dies, by their own blast.
	if (type == Bomb_Time)
		Hurt(slot, slot, 10000, DMG_BLAST);
}

int RoundToZeroInt(float value)
{
	return Source2ModMath.Float2Int(value);
}

/* ============================================================================
 *   Events
 * ========================================================================== */

public Source2ModAction OnPlayerDeath(IGameEvent event, bool post, bool &dontBroadcast)
{
	CCSPlayerController player = event.GetPlayerController("userid");
	if (player != NULL_ENTITY)
	{
		int slot = player.GetSlot();
		if (slot >= 0 && slot < MAX_PLAYERS)
			ClearSlot(slot, false);
	}
	return Action_Ignore;
}

public Source2ModAction OnRoundStart(IGameEvent event, bool post, bool &dontBroadcast)
{
	for (int i = 0; i < MAX_PLAYERS; i++)
		ClearSlot(i, false);
	return Action_Ignore;
}

public Source2ModAction OnClientDisconnect(ClientDisconnectContext ctx, bool post)
{
	int slot = ctx.slot.Get();
	if (slot >= 0 && slot < MAX_PLAYERS)
	{
		ClearSlot(slot, false);
		g_User[slot] = 0;
	}
	return Action_Ignore;
}

/* ============================================================================
 *   Chat and activity
 * ========================================================================== */

void ChatTo(int slot, const char[] text)
{
	CCSPlayerController player = Player(slot);
	if (player == NULL_ENTITY || player.IsBot())
		return;
	char prefix[64], line[640];
	Source2ModTranslations.Translate("Prefix", CPlayerSlot(slot), prefix, sizeof(prefix));
	Source2ModApi.Format(line, sizeof(line), " %s%s%s %s", CHAT_GREEN, prefix, CHAT_DEFAULT, text);
	player.PrintToChat(line);
}

void Reply(Source2ModCommandContext ctx, const char[] format, any ...)
{
	char text[512];
	CPlayerSlot slot = ctx.GetPlayerSlot();
	Source2ModTranslations.SetFormatTarget(slot);
	Source2ModApi.Format(text, sizeof(text), format, ...);
	Source2ModTranslations.SetFormatTarget(SOURCE2MOD_LANG_SERVER);

	CCSPlayerController player = Player(slot.Get());
	if (player == NULL_ENTITY || player.IsBot())
		Source2ModCommands.ReplyToCommand(ctx, "%s", text);
	else
		ChatTo(slot.Get(), text);
}

void CallerName(int slot, char[] buffer, int maxlen)
{
	CCSPlayerController player = Player(slot);
	if (player != NULL_ENTITY)
		player.GetPlayerName(buffer, maxlen);
	else
		Source2ModUtils.Copy(buffer, maxlen, "Console");
}

/**
 * What an admin did, in everybody's chat (each in their language) and the
 * log: {1} the admin, {2} the target (a phrase of common.phrases when
 * isPhrase), {3} the value.
 */
void ShowActivity(int admin, const char[] phrase, const char[] target, bool isPhrase, const char[] value = "")
{
	char adminName[MAX_NAME_LENGTH], shown[MAX_NAME_LENGTH], targetText[128], text[512];
	CallerName(admin, adminName, sizeof(adminName));

	if (g_Settings.activityEnabled)
	{
		for (int i = 0; i < MaxClients && i < MAX_PLAYERS; i++)
		{
			CCSPlayerController reader = Player(i);
			if (reader == NULL_ENTITY || reader.IsBot())
				continue;
			if (isPhrase)
				Source2ModTranslations.Translate(target, CPlayerSlot(i), targetText, sizeof(targetText));
			else
				Source2ModUtils.Copy(targetText, sizeof(targetText), target);
			if (g_Settings.activityNames || i == admin)
				Source2ModUtils.Copy(shown, sizeof(shown), adminName);
			else
				Source2ModTranslations.Translate("Anonymous Admin", CPlayerSlot(i), shown, sizeof(shown));
			Source2ModTranslations.FormatPhrase(text, sizeof(text), CPlayerSlot(i), phrase, shown, targetText, value);
			ChatTo(i, text);
			if (HasHud() && g_Settings.hudToasts)
				CustomHud.ShowToast(CPlayerSlot(i), HudToast_Info, "FUN COMMAND", text, 3.5);
		}
	}

	if (isPhrase)
		Source2ModTranslations.Translate(target, SOURCE2MOD_LANG_SERVER, targetText, sizeof(targetText));
	else
		Source2ModUtils.Copy(targetText, sizeof(targetText), target);
	Source2ModTranslations.FormatPhrase(text, sizeof(text), SOURCE2MOD_LANG_SERVER, phrase, adminName, targetText, value);
	char steamId[32];
	if (Player(admin) != NULL_ENTITY)
		Source2ModPermissions.GetPlayerSteamID(CPlayerSlot(admin), steamId, sizeof(steamId));
	else
		Source2ModUtils.Copy(steamId, sizeof(steamId), "console");
	Source2ModApi.Log("(%s) %s", steamId, text);
}

/* ============================================================================
 *   Arguments
 *
 * Split here rather than by the engine: its tokenizer breaks at ':' as well,
 * so a SteamID target ("STEAM_1:0:12345") would arrive in pieces.
 * ========================================================================== */

bool FindArg(const char[] line, int index, int &start, int &length)
{
	int pos = 0, current = 0;
	while (line[pos] != '\0')
	{
		while (line[pos] == ' ' || line[pos] == '\t')
			pos++;
		if (line[pos] == '\0')
			break;

		current++;
		bool quoted = line[pos] == '"';
		int begin = quoted ? pos + 1 : pos;
		int end = begin;
		while (line[end] != '\0' && (quoted ? line[end] != '"' : (line[end] != ' ' && line[end] != '\t')))
			end++;

		if (current == index)
		{
			start = begin;
			length = end - begin;
			return true;
		}
		pos = (quoted && line[end] == '"') ? end + 1 : end;
	}
	return false;
}

void GetArg(Source2ModCommandArgs args, int index, char[] buffer, int maxlen)
{
	char line[512];
	args.ArgS(line, sizeof(line));
	int start, length;
	buffer[0] = '\0';
	if (!FindArg(line, index, start, length))
		return;
	int n = length < maxlen - 1 ? length : maxlen - 1;
	for (int i = 0; i < n; i++)
		buffer[i] = line[start + i];
	buffer[n] = '\0';
}

/**
 * The players the first argument means, alive ones only, or the reason
 * there are none in the caller's reply. @return The count (0 on an error)
 */
int Targets(Source2ModCommandContext ctx, Source2ModCommandArgs args, const char[] usage, int targets[MAX_PLAYERS], char[] name, int nameLen, bool &isPhrase)
{
	char pattern[128];
	GetArg(args, 1, pattern, sizeof(pattern));
	if (pattern[0] == '\0')
	{
		Reply(ctx, "%t", usage);
		return 0;
	}
	int count = Source2ModTargeting.ProcessTargetString(pattern, ctx.GetPlayerSlot(), Target_Alive, targets, MAX_PLAYERS, name, nameLen, isPhrase);
	if (count <= 0)
	{
		char error[128];
		Source2ModTargeting.GetTargetErrorPhrase(count, error, sizeof(error));
		Reply(ctx, "%t", error);
		return 0;
	}
	return count;
}

// The optional second argument as a number; `def` when it is missing, -1 when
// it is not a number (the caller answers with the usage).
int IntArg(Source2ModCommandArgs args, int def)
{
	char text[32];
	GetArg(args, 2, text, sizeof(text));
	if (text[0] == '\0')
		return def;
	for (int i = 0; text[i] != '\0'; i++)
		if (text[i] < '0' || text[i] > '9')
			return -1;
	return Source2ModUtils.StringToInt(text);
}

/* ============================================================================
 *   Commands
 * ========================================================================== */

public void Cmd_Beacon(Source2ModCommandContext ctx, Source2ModCommandArgs args, bool post)
{
	int targets[MAX_PLAYERS]; char name[128]; bool isPhrase;
	int count = Targets(ctx, args, "Beacon Usage", targets, name, sizeof(name), isPhrase);
	for (int i = 0; i < count; i++)
	{
		Own(targets[i]);
		g_Beacon[targets[i]] = !g_Beacon[targets[i]];
	}
	if (count > 0)
		ShowActivity(ctx.GetPlayerSlot().Get(), "Activity Beacon", name, isPhrase);
}

public void Cmd_Freeze(Source2ModCommandContext ctx, Source2ModCommandArgs args, bool post)
{
	int seconds = IntArg(args, g_Settings.freezeSeconds);
	if (seconds < 0)
	{
		Reply(ctx, "%t", "Freeze Usage");
		return;
	}
	int targets[MAX_PLAYERS]; char name[128]; bool isPhrase;
	int count = Targets(ctx, args, "Freeze Usage", targets, name, sizeof(name), isPhrase);
	for (int i = 0; i < count; i++)
		Freeze(targets[i], seconds);
	if (count == 0)
		return;
	char value[16];
	Source2ModUtils.IntToString(seconds, value, sizeof(value));
	ShowActivity(ctx.GetPlayerSlot().Get(), seconds > 0 ? "Activity Freeze" : "Activity Unfreeze", name, isPhrase, value);
}

public void Cmd_Burn(Source2ModCommandContext ctx, Source2ModCommandArgs args, bool post)
{
	int seconds = IntArg(args, g_Settings.burnSeconds);
	if (seconds < 0)
	{
		Reply(ctx, "%t", "Burn Usage");
		return;
	}
	int targets[MAX_PLAYERS]; char name[128]; bool isPhrase;
	int count = Targets(ctx, args, "Burn Usage", targets, name, sizeof(name), isPhrase);
	for (int i = 0; i < count; i++)
		Burn(targets[i], seconds);
	if (count == 0)
		return;
	char value[16];
	Source2ModUtils.IntToString(seconds, value, sizeof(value));
	ShowActivity(ctx.GetPlayerSlot().Get(), seconds > 0 ? "Activity Burn" : "Activity Extinguish", name, isPhrase, value);
}

public void Cmd_TimeBomb(Source2ModCommandContext ctx, Source2ModCommandArgs args, bool post)   { ToggleBomb(ctx, args, Bomb_Time, "TimeBomb Usage", "Activity TimeBomb"); }
public void Cmd_FireBomb(Source2ModCommandContext ctx, Source2ModCommandArgs args, bool post)   { ToggleBomb(ctx, args, Bomb_Fire, "FireBomb Usage", "Activity FireBomb"); }
public void Cmd_FreezeBomb(Source2ModCommandContext ctx, Source2ModCommandArgs args, bool post) { ToggleBomb(ctx, args, Bomb_Freeze, "FreezeBomb Usage", "Activity FreezeBomb"); }

// A target with this bomb loses it; anybody else gets it, counting from the start.
void ToggleBomb(Source2ModCommandContext ctx, Source2ModCommandArgs args, BombType type, const char[] usage, const char[] activity)
{
	int targets[MAX_PLAYERS]; char name[128]; bool isPhrase;
	int count = Targets(ctx, args, usage, targets, name, sizeof(name), isPhrase);
	for (int i = 0; i < count; i++)
	{
		int slot = targets[i];
		Own(slot);
		if (g_Bomb[slot] == type)
			g_Bomb[slot] = Bomb_None;
		else
		{
			g_Bomb[slot] = type;
			g_BombTicks[slot] = g_Settings.bombTicks + 1;
		}
	}
	if (count > 0)
		ShowActivity(ctx.GetPlayerSlot().Get(), activity, name, isPhrase);
}

public void Cmd_Gravity(Source2ModCommandContext ctx, Source2ModCommandArgs args, bool post)
{
	char text[32];
	GetArg(args, 2, text, sizeof(text));
	float scale = text[0] != '\0' ? Source2ModUtils.StringToFloat(text) : 1.0;
	if (scale < 0.0 || scale > 10.0)
	{
		Reply(ctx, "%t", "Gravity Usage");
		return;
	}
	int targets[MAX_PLAYERS]; char name[128]; bool isPhrase;
	int count = Targets(ctx, args, "Gravity Usage", targets, name, sizeof(name), isPhrase);
	for (int i = 0; i < count; i++)
	{
		CCSPlayerPawn pawn = AlivePawn(targets[i]);
		if (pawn != NULL_ENTITY)
			pawn.m_flGravityScale = scale;
	}
	if (count == 0)
		return;
	char value[16];
	Source2ModApi.Format(value, sizeof(value), "%.2f", scale);
	ShowActivity(ctx.GetPlayerSlot().Get(), "Activity Gravity", name, isPhrase, value);
}

public void Cmd_Blind(Source2ModCommandContext ctx, Source2ModCommandArgs args, bool post)
{
	int amount = IntArg(args, 0);
	if (amount < 0 || amount > 255)
	{
		Reply(ctx, "%t", "Blind Usage");
		return;
	}
	int targets[MAX_PLAYERS]; char name[128]; bool isPhrase;
	int count = Targets(ctx, args, "Blind Usage", targets, name, sizeof(name), isPhrase);
	for (int i = 0; i < count; i++)
		Blind(targets[i], amount);
	if (count == 0)
		return;
	char value[16];
	Source2ModUtils.IntToString(amount, value, sizeof(value));
	ShowActivity(ctx.GetPlayerSlot().Get(), amount > 0 ? "Activity Blind" : "Activity Unblind", name, isPhrase, value);
}

public void Cmd_Noclip(Source2ModCommandContext ctx, Source2ModCommandArgs args, bool post)
{
	int targets[MAX_PLAYERS]; char name[128]; bool isPhrase;
	int count = Targets(ctx, args, "Noclip Usage", targets, name, sizeof(name), isPhrase);
	for (int i = 0; i < count; i++)
	{
		CCSPlayerPawn pawn = AlivePawn(targets[i]);
		if (pawn != NULL_ENTITY)
			pawn.SetMoveType(pawn.m_MoveType == MOVETYPE_NOCLIP ? MOVETYPE_WALK : MOVETYPE_NOCLIP);
	}
	if (count > 0)
		ShowActivity(ctx.GetPlayerSlot().Get(), "Activity Noclip", name, isPhrase);
}

/* ============================================================================
 *   Fun Menu (Panorama HUD with CenterHtmlMenu fallback)
 * ========================================================================== */

public void Cmd_FunMenu(Source2ModCommandContext ctx, Source2ModCommandArgs args, bool post)
{
	int slot = ctx.GetPlayerSlot().Get();
	CCSPlayerController p = Player(slot);
	if (p == NULL_ENTITY || p.IsBot())
		return;
	OpenFunMainMenu(slot);
}

void OpenFunMainMenu(int slot)
{
	bool canNoclip = Source2ModPermissions.PlayerHasPermission(CPlayerSlot(slot), PERM_NOCLIP);
	if (HasHud() && g_Settings.hudMenu)
	{
		CloseFunHudMenu(slot);
		CustomHudMenu menu = new CustomHudMenu("FUN COMMANDS");
		menu.Position = HudMenu_Left;
		menu.DimBackground = false;
		menu.CaptureInput = false;
		menu.CaptureWhenDead = true;
		menu.AddOption("Beacon\nTOGGLE", HudFun_Action, Fun_Beacon);
		menu.AddOption("Freeze\nEFFECT", HudFun_Action, Fun_Freeze);
		menu.AddOption("Burn\nEFFECT", HudFun_Action, Fun_Burn);
		menu.AddOption("Time Bomb\nEXPLOSIVE", HudFun_Action, Fun_TimeBomb);
		menu.AddOption("Fire Bomb\nINCENDIARY", HudFun_Action, Fun_FireBomb);
		menu.AddOption("Freeze Bomb\nCRYO", HudFun_Action, Fun_FreezeBomb);
		menu.AddOption("Low Gravity\n0.5x", HudFun_Action, Fun_Gravity);
		menu.AddOption("Blind\nFLASH", HudFun_Action, Fun_Blind);
		if (canNoclip)
			menu.AddOption("Noclip\nTOGGLE", HudFun_Action, Fun_Noclip);
		g_FunHudMenu[slot] = menu;
		menu.Open(CPlayerSlot(slot));
		return;
	}

	CenterHtmlMenu menu = new CenterHtmlMenu("Fun Commands");
	menu.PostSelect = PostSelect_Close;
	menu.OnEnd(FunMenu_End);
	menu.AddMenuOption("Beacon", HtmlFun_Action, Fun_Beacon);
	menu.AddMenuOption("Freeze", HtmlFun_Action, Fun_Freeze);
	menu.AddMenuOption("Burn", HtmlFun_Action, Fun_Burn);
	menu.AddMenuOption("Time Bomb", HtmlFun_Action, Fun_TimeBomb);
	menu.AddMenuOption("Fire Bomb", HtmlFun_Action, Fun_FireBomb);
	menu.AddMenuOption("Freeze Bomb", HtmlFun_Action, Fun_FreezeBomb);
	menu.AddMenuOption("Low Gravity (0.5x)", HtmlFun_Action, Fun_Gravity);
	menu.AddMenuOption("Blind", HtmlFun_Action, Fun_Blind);
	if (canNoclip)
		menu.AddMenuOption("Noclip", HtmlFun_Action, Fun_Noclip);
	Source2ModMenus.OpenCenterHtmlMenu(Player(slot), menu);
}

public void FunMenu_End(CCSPlayerController player, CenterHtmlMenu menu, CenterHtmlMenuEnd reason)
{
	delete menu;
}

public void HudFun_Action(CCSPlayerController player, CustomHudMenu menu, int option, any data)
{
	int slot = player.GetSlot();
	g_FunMenuAction[slot] = view_as<FunAction>(data);
	Source2ModScheduler.NextFrame(Task_OpenFunPlayers, Source2ModClients.GetUserId(CPlayerSlot(slot)));
}

public void HtmlFun_Action(CCSPlayerController player, CenterHtmlMenu menu, int option, any data)
{
	int slot = player.GetSlot();
	g_FunMenuAction[slot] = view_as<FunAction>(data);
	Source2ModScheduler.NextFrame(Task_OpenFunPlayers, Source2ModClients.GetUserId(CPlayerSlot(slot)));
}

public void Task_OpenFunPlayers(any userId)
{
	CPlayerSlot s = Source2ModClients.FromUserId(userId);
	if (s.Get() >= 0 && Player(s.Get()) != NULL_ENTITY)
		OpenFunPlayersMenu(s.Get());
}

void OpenFunPlayersMenu(int slot)
{
	if (HasHud() && g_Settings.hudMenu)
	{
		CloseFunHudMenu(slot);
		CustomHudMenu menu = new CustomHudMenu("SELECT TARGET");
		menu.Position = HudMenu_Left;
		menu.DimBackground = false;
		menu.CaptureInput = false;
		menu.CaptureWhenDead = true;

		char name[MAX_NAME_LENGTH], label[192], sub[32];
		int count = 0;
		for (int i = 0; i < MaxClients && i < MAX_PLAYERS; i++)
		{
			CCSPlayerPawn pawn = AlivePawn(i);
			if (pawn == NULL_ENTITY)
				continue;
			CCSPlayerController p = Player(i);
			p.GetPlayerName(name, sizeof(name));
			bool immune = (i != slot) && !Source2ModPermissions.CanTarget(CPlayerSlot(slot), CPlayerSlot(i));
			int team = p.GetTeam();
			if (immune)
				Source2ModUtils.Copy(sub, sizeof(sub), "IMMUNE");
			else
				Source2ModApi.Format(sub, sizeof(sub), "%s | %d HP", team == CS_TEAM_CT ? "CT" : (team == CS_TEAM_T ? "T" : "SPEC"), pawn.m_iHealth);
			Source2ModApi.Format(label, sizeof(label), "%s\n%s", name, sub);
			menu.AddOption(label, HudFun_Player, Source2ModClients.GetUserId(CPlayerSlot(i)), immune);
			count++;
		}
		if (count == 0)
			menu.AddOption("No alive players", HudFun_Player, -1, true);
		g_FunHudMenu[slot] = menu;
		menu.Open(CPlayerSlot(slot));
		return;
	}

	CenterHtmlMenu menu = new CenterHtmlMenu("Select Target");
	menu.PostSelect = PostSelect_Close;
	menu.OnEnd(FunMenu_End);
	char name[MAX_NAME_LENGTH];
	int count = 0;
	for (int i = 0; i < MaxClients && i < MAX_PLAYERS; i++)
	{
		if (AlivePawn(i) == NULL_ENTITY)
			continue;
		Player(i).GetPlayerName(name, sizeof(name));
		bool immune = (i != slot) && !Source2ModPermissions.CanTarget(CPlayerSlot(slot), CPlayerSlot(i));
		menu.AddMenuOption(name, HtmlFun_Player, Source2ModClients.GetUserId(CPlayerSlot(i)), immune);
		count++;
	}
	if (count == 0)
		menu.AddMenuOption("No alive players", HtmlFun_Player, -1, true);
	Source2ModMenus.OpenCenterHtmlMenu(Player(slot), menu);
}

public void HudFun_Player(CCSPlayerController player, CustomHudMenu menu, int option, any data)
{
	int slot = player.GetSlot();
	CloseFunHudMenu(slot);
	if (data >= 0)
		ExecuteFunMenu(slot, data);
}

public void HtmlFun_Player(CCSPlayerController player, CenterHtmlMenu menu, int option, any data)
{
	if (data >= 0)
		ExecuteFunMenu(player.GetSlot(), data);
}

void ExecuteFunMenu(int admin, int targetUserId)
{
	CPlayerSlot targetSlot = Source2ModClients.FromUserId(targetUserId);
	int target = targetSlot.Get();
	CCSPlayerPawn pawn = AlivePawn(target);
	if (pawn == NULL_ENTITY)
		return;
	if (target != admin && !Source2ModPermissions.CanTarget(CPlayerSlot(admin), targetSlot))
		return;

	char name[MAX_NAME_LENGTH], value[16];
	Player(target).GetPlayerName(name, sizeof(name));
	switch (g_FunMenuAction[admin])
	{
		case Fun_Beacon:
		{
			Own(target);
			g_Beacon[target] = !g_Beacon[target];
			ShowActivity(admin, "Activity Beacon", name, false);
		}
		case Fun_Freeze:
		{
			int sec = g_FreezeUntil[target] != 0.0 ? 0 : g_Settings.freezeSeconds;
			Freeze(target, sec);
			Source2ModUtils.IntToString(sec, value, sizeof(value));
			ShowActivity(admin, sec > 0 ? "Activity Freeze" : "Activity Unfreeze", name, false, value);
		}
		case Fun_Burn:
		{
			int sec = g_BurnUntil[target] != 0.0 ? 0 : g_Settings.burnSeconds;
			Burn(target, sec);
			Source2ModUtils.IntToString(sec, value, sizeof(value));
			ShowActivity(admin, sec > 0 ? "Activity Burn" : "Activity Extinguish", name, false, value);
		}
		case Fun_TimeBomb:
		{
			Own(target);
			g_Bomb[target] = g_Bomb[target] == Bomb_Time ? Bomb_None : Bomb_Time;
			g_BombTicks[target] = g_Settings.bombTicks + 1;
			ShowActivity(admin, "Activity TimeBomb", name, false);
		}
		case Fun_FireBomb:
		{
			Own(target);
			g_Bomb[target] = g_Bomb[target] == Bomb_Fire ? Bomb_None : Bomb_Fire;
			g_BombTicks[target] = g_Settings.bombTicks + 1;
			ShowActivity(admin, "Activity FireBomb", name, false);
		}
		case Fun_FreezeBomb:
		{
			Own(target);
			g_Bomb[target] = g_Bomb[target] == Bomb_Freeze ? Bomb_None : Bomb_Freeze;
			g_BombTicks[target] = g_Settings.bombTicks + 1;
			ShowActivity(admin, "Activity FreezeBomb", name, false);
		}
		case Fun_Gravity:
		{
			float scale = pawn.m_flGravityScale < 0.9 ? 1.0 : 0.5;
			pawn.m_flGravityScale = scale;
			Source2ModApi.Format(value, sizeof(value), "%.2f", scale);
			ShowActivity(admin, "Activity Gravity", name, false, value);
		}
		case Fun_Blind:
		{
			int amount = pawn.m_flFlashMaxAlpha > 1.0 ? 0 : 255;
			Blind(target, amount);
			Source2ModUtils.IntToString(amount, value, sizeof(value));
			ShowActivity(admin, amount > 0 ? "Activity Blind" : "Activity Unblind", name, false, value);
		}
		case Fun_Noclip:
		{
			if (!Source2ModPermissions.PlayerHasPermission(CPlayerSlot(admin), PERM_NOCLIP))
				return;
			pawn.SetMoveType(pawn.m_MoveType == MOVETYPE_NOCLIP ? MOVETYPE_WALK : MOVETYPE_NOCLIP);
			ShowActivity(admin, "Activity Noclip", name, false);
		}
	}
}
