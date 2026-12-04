const std = @import("std");

pub const deploy_ticks: u8 = 20;
pub const king_warmup_ticks: u8 = 80;
pub const units_tile = 1600;
pub const max_units = 128;
pub const regulation_ticks: u64 = 3 * 60 * 20;
pub const overtime_ticks: u64 = 2 * 60 * 20;
pub const elixir_max: u8 = 10;
pub const elixir_ticks: u8 = 56;

// `speed` in the unit stats is the number from the wiki (Slow 45, Medium 60, Fast 90, Very Fast 120) and means
// tiles per MINUTE: 60 = 1 tile per second. One tick is 50 ms and a tile is 1600 world units, so 60 has to be
// 80 units per tick. (Before this it was used as 60 units per tick = 0.75 tile/s, a quarter too slow.)
// speed_num / speed_den is that factor: the one place to tune the walking speed of everything.
pub const speed_num: i64 = 4;
pub const speed_den: i64 = 3;

// flying units walk at the speed of the table, like everything else (1/1; they used to be halved, that was reverted)
pub const fly_speed_num: i64 = 1;
pub const fly_speed_den: i64 = 1;

pub const team1_first_y: u32 = 17;
pub const team0_last_y: u32 = 14;

pub const Cell = enum { empty, tower, river, nothing, bridge };

pub var units: [max_units]Unit = undefined;
pub var unit_count: usize = 0;
pub var alive_mask: u8 = 0b111111;
pub var tick_no: u64 = 0;
pub var next_id: u32 = 1;
pub var elixir = [2]u8{ 5, 5 };
var elixir_timer = [2]u8{ 0, 0 };

pub const UnitStats = struct {
    cost: u8,
    hp: u16 = 0,
    damage: u16 = 0,
    speed: u16 = 0,
    range: u16 = 0,
    first_hit_ticks: u8 = 0,
    hit_ticks: u8 = 0,
    size: u16 = 500,
    aggro_radius: u16 = 8800,
    can_jump: u8 = 0,
    love_buildings: u8 = 0,
    attack_air: u8 = 0,
    fly: u8 = 0,
    is_building: u8 = 0,
    // weight is also the pushing strength: the heavier body shoves the lighter one away,
    // equal weights do not shove each other, they just walk around one another
    weight: u8 = 1,
    count: u8 = 1,
    splash: u16 = 0,
    slow: u8 = 0,
    stun: u8 = 0,
    knockback: u16 = 0,
    tower_damage: u16 = 0,
    is_spell: u8 = 0,
    spawn_damage: u16 = 0,
    spawn_radius: u16 = 0,
    spawn_slow: u8 = 0,
    life_sec: u8 = 0,
    projectile: u16 = 0,
    stagger: u8 = 0,
    // shield: separate hp pool; damage beyond it is lost (never spills into hp)
    shield: u16 = 0,
    // death damage (area) and units spawned on death
    death_damage: u16 = 0,
    death_radius: u16 = 0,
    death_delay: u8 = 0,
    death_spawn: ?*const UnitStats = null,
    death_spawn_count: u8 = 0,
    // extra group placed together with the card (goblin gang, rascals)
    companion: ?*const UnitStats = null,
    companion_count: u8 = 0,
    // periodic spawner (furnace)
    spawn_unit: ?*const UnitStats = null,
    spawn_every: u16 = 0,
    // spirits: jump onto the target (invulnerable) and explode
    suicide: u8 = 0,
    chain: u8 = 0,
    heal: u16 = 0,
    heal_radius: u16 = 0,
    // invisible while walking until it attacks (suspicious bush)
    stealth: u8 = 0,
    die_on_hit: u8 = 0,
    // charge (battle ram)
    charge_range: u16 = 0,
    charge_speed: u16 = 0,
    charge_damage: u16 = 0,
    // damage stages that ramp up on the same target (inferno dragon)
    ramp_dmg2: u16 = 0,
    ramp_dmg3: u16 = 0,
    ramp_stage_ticks: u8 = 40,
    // stun resets the charge to a full cooldown (sparky)
    reset_on_stun: u8 = 0,
    // shots continue through the target (firecracker)
    shrapnel_range: u16 = 0,
    shrapnel_width: u16 = 0,
    recoil: u16 = 0,
    // placement footprint in tiles (fw along x, fh along y). Units are round (circle of `size`),
    // buildings are rounded rectangles of exactly this footprint.
    fw: u8 = 1,
    fh: u8 = 1,
    // picture of this unit on the arena (null = its own card): goblin gang uses the goblin / spear goblin art
    icon: ?*const UnitStats = null,
    // the attack hits twice: both hits on one target, or one hit on each of the two closest targets (electro wizard)
    multi: u8 = 0,
    // stun (ticks) of the area hit when it is deployed
    spawn_stun: u8 = 0,
    // leap (mega knight): a ground enemy in aggro and not closer than leap_min -> stands leap_ticks, then jumps on it
    leap_ticks: u8 = 0,
    leap_min: u16 = 0,
    // leaves a rage zone (ticks it lasts) where it dies (lumberjack)
    death_rage: u8 = 0,
    // at half hp or less the unit turns into this building on the spot (cannon cart); the hp it has stays
    half_form: ?*const UnitStats = null,
    // placed on ANY walkable cell (also the enemy half, never the river / a tower / a building); it is not
    // there at once: it digs for this many ticks instead of the normal deploy wait (miner)
    dig_ticks: u8 = 0,
    // spawner: how many units per wave and when the first wave comes (0 = spawn_every); witch / night witch
    spawn_count: u8 = 1,
    spawn_first: u16 = 0,
    // dash (bandit): a ground enemy between dash_min and dash_max away -> invulnerable dash to it, double hit
    dash_min: u16 = 0,
    dash_max: u16 = 0,
    // death slow (ticks) on everything of the enemy near the death spot, radius = death_radius (ice golem)
    death_slow: u8 = 0,
    // a spell that leaves a rage zone (ticks it lasts) where it lands (the Rage card)
    rage_zone: u8 = 0,
    // thrown axe that flies out through the line, hangs a moment and comes back, hitting on the way out AND back;
    // the next throw waits for it to be back (executioner)
    boomerang: u8 = 0,

    // ---- update 9: the mechanics of the rest of the wiki roster
    // a ranged unit that cannot hit what is closer than this (mortar, goblin machine's rocket)
    min_range: u16 = 0,
    // ticks a building spends being built before it works (mortar, x-bow: 3.5 s); 0 = the normal 1 tick
    build_ticks: u8 = 0,
    // elixir the owner gets every spawn_every ticks (elixir collector)
    gen_elixir: u8 = 0,
    // the spawner works only while an enemy is this close (goblin hut)
    spawn_near: u16 = 0,
    // the spawner dies after its first wave (phoenix egg hatches once)
    expire_spawn: u8 = 0,
    // stealth: ticks it stays visible after its last blow before it hides again (royal ghost, 2 s); 0 = at once
    stealth_delay: u8 = 0,
    // the opponent gets this much elixir when this unit dies (elixir golem)
    elixir_on_death: u8 = 0,
    // shotgun: `pellets` hit at once up to pellet_full away, further out fewer of them arrive (hunter, firecracker)
    pellets: u8 = 0,
    pellet_full: u16 = 0,
    // the blow jumps on to the nearest enemies: chain_hits targets in all, each hop at most chain_range (electro dragon)
    chain_hits: u8 = 0,
    chain_range: u16 = 0,
    // melee attackers take this much back and are stunned (electro giant); a tower that hits it takes reflect_tower
    reflect_dmg: u16 = 0,
    reflect_tower: u16 = 0,
    reflect_stun: u8 = 0,
    // a second weapon that works on its own while the body does something else (goblin giant's backpack goblins,
    // ram rider's bola, goblin machine's rocket): its numbers are those of the helper stats, rider_count shots per volley
    rider: ?*const UnitStats = null,
    rider_count: u8 = 0,
    // never aims at towers (the ram rider's bola hits troops only)
    no_tower: u8 = 0,
    // enchant (rune giant): up to enchant_max friendly troops within enchant_range deal enchant_bonus extra on every
    // 3rd blow, for as long as she lives and 5 s after
    enchant_max: u8 = 0,
    enchant_range: u16 = 0,
    enchant_bonus: u16 = 0,
    // curse (mother witch): a troop hit by it is cursed for this many seconds and turns into a cursed hog for the
    // cursing team if it dies meanwhile (troops that spawn something when they die are immune)
    curse: u8 = 0,
    // parry (ronin): blocks one melee blow and hits the attacker back for double, then needs this many ticks
    parry_ticks: u8 = 0,
    // hook (fisherman): a ground troop between hook_min and hook_max away is pulled up to him, every hook_ticks
    hook_min: u16 = 0,
    hook_max: u16 = 0,
    hook_ticks: u8 = 0,
    // heals friendly troops around it every aura_every ticks while it is hitting (battle healer); spawn_heal once on landing
    aura_heal: u16 = 0,
    aura_radius: u16 = 0,
    aura_every: u8 = 0,
    spawn_heal: u16 = 0,
    // a card that comes out in another form when the owner has enough elixir (spirit empress: 6 or more -> dragon)
    alt_form: ?*const UnitStats = null,
    // the group stands in one row across the lane (royal recruits)
    spawn_line: u8 = 0,
    // update 10: evolutions and heroes
    // damage taken is cut by this percent while the unit is not hitting (evolved knight)
    idle_cut: u8 = 0,
    // percent of the damage dealt that comes back as hp (may go up to double hp: bats, pekka)
    lifesteal: u8 = 0,
    // hero ability id (0 = none); the button (ab_cost elixir) fires it once (see useAbility / heroFire)
    hero: u8 = 0,
    // 1 = evolved version, 2 = hero version (shown by the client as a frame on the card and the unit)
    variant: u8 = 0,
    // update 17: an evolution card: the plain card it comes from, and how many times that has to be played before the next
    // play is the evolved one (the wiki's cycles: with 2, every 3rd play is evolved). See place().
    evo_of: ?*const UnitStats = null,
    evo_cycles: u8 = 0,
    // update 12: id of the evolution mechanic (EVO_* below), 0 = none
    evo: u8 = 0,
    // a rolling spell (barbarian barrel): rolls this far from where it is put, `splash` is the half width,
    // `companion` comes out where it stops
    roll: u16 = 0,

    // ---- update 13: champions. One card, one ability that the player fires with a button (not by itself like a
    // hero's); the button costs `ab_cost` elixir and then needs `ab_cooldown` ticks to come back
    champ: u8 = 0,
    ab_cost: u8 = 0,
    ab_cooldown: u16 = 0,

    // update 18: nothing can aim at it (shadow skeletons, the lumberjack's ghost); spells and splash still reach it
    shadow: u8 = 0,

    // update 19: the id of the mechanic of a spell that is more than one blow (SP_* below, 0 = a plain area hit)
    spell: u8 = 0,
};

// update 19: the rest of the wiki's spells (numbers are level 11)
pub const SP_NONE: u8 = 0;
pub const SP_VOLLEYS: u8 = 1; // arrows: 3 volleys
pub const SP_POISON: u8 = 2; // 8 pulses, slows a little
pub const SP_QUAKE: u8 = 3; // earthquake: 3 pulses, ground only, slows, 3.5 times the damage on buildings
pub const SP_TORNADO: u8 = 4; // pulls the enemy to its centre
pub const SP_CURSE: u8 = 5; // goblin curse: what dies in it comes back as a goblin
pub const SP_VINES: u8 = 6; // the 3 strongest are held and hurt
pub const SP_VOID: u8 = 7; // the fewer there are in it, the harder it hits
pub const SP_GRAVEYARD: u8 = 8; // a skeleton every 0.5 s
pub const SP_DELIVERY: u8 = 9; // royal delivery: a box that hurts and brings a recruit (own side only)
pub const SP_LIGHTNING: u8 = 10; // the 3 strongest are hit and stunned
pub const SP_CLONE: u8 = 11; // duplicates the friendly troops in it (1 hp each)
pub const SP_MIRROR: u8 = 12; // plays the card that was played last, for 1 more elixir
pub const SP_LOG: u8 = 13; // a rolling log: hurts and shoves the ground troops on its way (own side only)
pub const SP_FX: u8 = 14; // only a picture on the ground (the zone does nothing)

// update 12: evolution mechanics (the numbers are the wiki's, level 11)
pub const EVO_BARBARIANS: u8 = 1;
pub const EVO_ELITE: u8 = 2;
pub const EVO_PEKKA: u8 = 3;
pub const EVO_ARCHERS: u8 = 4;
pub const EVO_BOMBER: u8 = 5;
pub const EVO_VALKYRIE: u8 = 6;
pub const EVO_ROYAL_GIANT: u8 = 7;
pub const EVO_MEGA_KNIGHT: u8 = 8;
pub const EVO_TESLA: u8 = 9;
pub const EVO_WIZARD: u8 = 10;
pub const EVO_GOBLIN_GIANT: u8 = 11;
pub const EVO_MUSKETEER: u8 = 12;
pub const EVO_CANNON: u8 = 13;
pub const EVO_DART: u8 = 14;
pub const EVO_HUNTER: u8 = 15;
pub const EVO_INFERNO: u8 = 16;
pub const EVO_SKEL_BARREL: u8 = 17;
pub const EVO_FURNACE: u8 = 18;
pub const EVO_SKELETONS: u8 = 19;
pub const EVO_ICE_SPIRIT: u8 = 20;
pub const EVO_EXECUTIONER: u8 = 21;
pub const EVO_PRINCESS: u8 = 22;
pub const EVO_MORTAR: u8 = 23;
pub const EVO_ZAP: u8 = 24;
pub const EVO_GIANT: u8 = 25;
pub const EVO_WITCH: u8 = 26;
pub const EVO_DRILL: u8 = 27;
pub const EVO_GHOST: u8 = 28;
pub const EVO_LUMBER: u8 = 29;
pub const EVO_GERRY: u8 = 30;
pub const EVO_SHADOW: u8 = 31;
pub const EVO_LJ_GHOST: u8 = 32;

// update 16: the heroes work with the button too (see useAbility). Ids of the hero abilities are in heroFire; the
// goblins' one is special: the banner the last goblin drops carries it (goblin_banner)
pub const HERO_GOBLINS: u8 = 7;

fn pct16(v: u16, p: u32) u16 {
    return @intCast(@min(@as(u32, 65535), @as(u32, v) * p / 100));
}
fn pct8(v: u8, p: u32) u8 {
    return @intCast(@min(@as(u32, 255), @as(u32, v) * p / 100));
}

pub const hog_rider = UnitStats{
    .hp = 1697,
    .damage = 317,
    .speed = 120,
    .range = 1280,
    .first_hit_ticks = 12,
    .hit_ticks = 32,
    .cost = 4,
    .size = 960, // collision radius 0.6 tiles
    .can_jump = 1,
    .love_buildings = 1,
    .aggro_radius = 15200,
    .weight = 1,
};

pub const knight = UnitStats{
    .hp = 1766,
    .damage = 202,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 10,
    .hit_ticks = 24,
    .cost = 3,
    .size = 800, // collision radius 0.5 tiles
};

pub const giant = UnitStats{
    .hp = 3968,
    .damage = 253,
    .speed = 45,
    .range = 1920,
    .first_hit_ticks = 10,
    .hit_ticks = 30,
    .cost = 5,
    .love_buildings = 1,
    .size = 1200, // collision radius 0.75 tiles
    .aggro_radius = 12000,
    .weight = 3,
};

pub const mini_pekka = UnitStats{
    .hp = 1390,
    .damage = 755,
    .speed = 90,
    .range = 1280,
    .first_hit_ticks = 10,
    .hit_ticks = 32,
    .cost = 4,
    .size = 720, // collision radius 0.45 tiles
};

pub const musketeer = UnitStats{
    .hp = 721,
    .damage = 217,
    .speed = 60,
    .range = 9600,
    .first_hit_ticks = 14,
    .hit_ticks = 20,
    .cost = 4,
    .size = 800, // collision radius 0.5 tiles
    .projectile = 1000,
    .attack_air = 1,
    .aggro_radius = 9600,
    .weight = 0,
};

pub const baby_dragon = UnitStats{
    .hp = 1152,
    .damage = 168,
    .speed = 90,
    .range = 5600,
    .first_hit_ticks = 6,
    .hit_ticks = 30,
    .cost = 4,
    .size = 800, // collision radius 0.5 tiles
    .projectile = 1000,
    .attack_air = 1,
    .fly = 1,
    .splash = 2400,
};

pub const goblins = UnitStats{
    .hp = 202,
    .damage = 125,
    .speed = 120,
    .range = 800,
    .first_hit_ticks = 12,
    .hit_ticks = 22,
    .cost = 2,
    .size = 800, // collision radius 0.5 tiles
    .count = 4,
    .stagger = 4,
    .weight = 0,
};

pub const skeleton_army = UnitStats{
    .hp = 81,
    .damage = 81,
    .speed = 90,
    .range = 800,
    .first_hit_ticks = 10,
    .hit_ticks = 22,
    .cost = 3,
    .size = 800, // collision radius 0.5 tiles
    .count = 15,
    .weight = 0,
};

pub const ice_wizard = UnitStats{
    .hp = 688,
    .damage = 89,
    .speed = 60,
    .range = 8800,
    .first_hit_ticks = 10,
    .hit_ticks = 34,
    .cost = 3,
    .size = 800, // collision radius 0.5 tiles
    .projectile = 700,
    .attack_air = 1,
    .splash = 2400,
    .slow = 50,
    .spawn_damage = 84,
    .spawn_radius = 4800,
    .spawn_slow = 20,
    .weight = 0,
};

pub const cannon = UnitStats{
    .hp = 824,
    .damage = 212,
    .range = 8800,
    .first_hit_ticks = 20,
    .hit_ticks = 20,
    .cost = 3,
    .projectile = 1000,
    .size = 2400,
    .fw = 3,
    .fh = 3,
    .is_building = 1,
    .weight = 2,
    .life_sec = 30,
};

pub const zap = UnitStats{
    .cost = 2,
    .damage = 192,
    .tower_damage = 48,
    .splash = 4000,
    .stun = 10,
    .is_spell = 1,
};

// Epic - Rage (level 11): radius 3 tiles, 4.5 s, +30% speed and attack speed for troops and buildings; the bottle
// also hurts the enemy once when it breaks (same numbers as the lumberjack's)
pub const rage_card = UnitStats{
    .cost = 2,
    .damage = 179,
    .tower_damage = 54,
    .splash = 4800,
    .rage_zone = 90,
    .is_spell = 1,
};

// Common - Archers (level 11)
pub const archers = UnitStats{
    .hp = 304,
    .damage = 112,
    .speed = 60,
    .range = 8000,
    .first_hit_ticks = 10,
    .hit_ticks = 18,
    .cost = 3,
    .size = 800, // collision radius 0.5 tiles
    .count = 2,
    .attack_air = 1,
    .projectile = 600,
};

// Common - Barbarians (level 11)
pub const barbarians = UnitStats{
    .hp = 716,
    .damage = 192,
    .speed = 60,
    .range = 1120,
    .first_hit_ticks = 8,
    .hit_ticks = 28,
    .cost = 5,
    .size = 800, // collision radius 0.5 tiles
    .count = 5,
};

// Common - Bats (level 11)
pub const bats = UnitStats{
    .hp = 81,
    .damage = 81,
    .speed = 120,
    .range = 1920,
    .first_hit_ticks = 12,
    .hit_ticks = 26,
    .cost = 2,
    .size = 800, // collision radius 0.5 tiles
    .count = 5,
    .attack_air = 1,
    .fly = 1,
};

// Common - Bomber (level 11)
pub const bomber = UnitStats{
    .hp = 304,
    .damage = 212,
    .speed = 60,
    .range = 7200,
    .first_hit_ticks = 4,
    .hit_ticks = 36,
    .cost = 2,
    .size = 800, // collision radius 0.5 tiles
    .projectile = 400,
    .splash = 2400,
};

// Common - Elite Barbarians (level 11)
pub const elite_barbarians = UnitStats{
    .hp = 1341,
    .damage = 384,
    .speed = 90,
    .range = 1920,
    .first_hit_ticks = 10,
    .hit_ticks = 28,
    .cost = 6,
    .size = 800, // collision radius 0.5 tiles
    .count = 2,
};

// Common - Fire Spirit (level 11)
pub const fire_spirit = UnitStats{
    .hp = 215,
    .damage = 207,
    .speed = 120,
    .range = 4000,
    .first_hit_ticks = 10,
    .hit_ticks = 20,
    .cost = 1,
    .size = 640, // collision radius 0.4 tiles
    .attack_air = 1,
    .splash = 3680,
    .suicide = 1,
};

// Common - Goblin Gang (level 11)
pub const goblin_gang = UnitStats{
    .hp = 202,
    .damage = 120,
    .speed = 120,
    .range = 800,
    .first_hit_ticks = 12,
    .hit_ticks = 22,
    .cost = 3,
    .count = 3,
    .size = 800, // collision radius 0.5 tiles
    .weight = 0,
    .companion = &gang_spear_goblin,
    .companion_count = 3,
    .icon = &goblins,
};

// Common - Ice Spirit (level 11)
pub const ice_spirit = UnitStats{
    .hp = 215,
    .damage = 110,
    .speed = 120,
    .range = 4000,
    .first_hit_ticks = 10,
    .hit_ticks = 20,
    .cost = 1,
    .size = 640, // collision radius 0.4 tiles
    .attack_air = 1,
    .splash = 2400,
    .stun = 22,
    .suicide = 1,
};

// Common - Minion Horde (level 11)
pub const minion_horde = UnitStats{
    .hp = 230,
    .damage = 107,
    .speed = 90,
    .range = 4000,
    .first_hit_ticks = 10,
    .hit_ticks = 22,
    .cost = 5,
    .size = 800, // collision radius 0.5 tiles
    .count = 6,
    .attack_air = 1,
    .fly = 1,
    .projectile = 1000,
};

// Common - Minions (level 11)
pub const minions = UnitStats{
    .hp = 230,
    .damage = 107,
    .speed = 90,
    .range = 4000,
    .first_hit_ticks = 10,
    .hit_ticks = 24,
    .cost = 3,
    .size = 800, // collision radius 0.5 tiles
    .count = 3,
    .attack_air = 1,
    .fly = 1,
    .projectile = 1000,
};

// Common - Royal Giant (level 11)
pub const royal_giant = UnitStats{
    .hp = 3164,
    .damage = 307,
    .speed = 45,
    .range = 8000,
    .first_hit_ticks = 18,
    .hit_ticks = 36,
    .cost = 6,
    .love_buildings = 1,
    .projectile = 1000,
    .weight = 3,
    .size = 1200, // collision radius 0.75 tiles
};

// Common - Skeleton Barrel (level 11)
pub const skeleton_barrel = UnitStats{
    .hp = 532,
    .damage = 0,
    .speed = 90,
    .range = 560,
    .first_hit_ticks = 1,
    .hit_ticks = 22,
    .cost = 3,
    .size = 800, // collision radius 0.5 tiles
    .count = 1, // ONE flying barrel; the seven skeletons come out when it drops
    .fly = 1,
    .love_buildings = 1,
    .death_damage = 145,
    .death_radius = 3200,
    .death_spawn = &skeletons,
    .death_spawn_count = 7,
    .die_on_hit = 1,
};

// Common - Skeletons (level 11)
pub const skeletons = UnitStats{
    .hp = 81,
    .damage = 81,
    .speed = 90,
    .range = 800,
    .first_hit_ticks = 10,
    .hit_ticks = 22,
    .cost = 1,
    .size = 800, // collision radius 0.5 tiles
    .count = 3,
    .weight = 0,
};

// Common - Spear Goblins (level 11)
pub const spear_goblins = UnitStats{
    .hp = 133,
    .damage = 81,
    .speed = 120,
    .range = 8000,
    .first_hit_ticks = 10,
    .hit_ticks = 32,
    .cost = 2,
    .size = 800, // collision radius 0.5 tiles
    .count = 3,
    .attack_air = 1,
    .projectile = 500,
};

// Rare - Battle Ram (level 11)
pub const battle_ram = UnitStats{
    .hp = 967,
    .damage = 286,
    .speed = 60,
    .range = 800,
    .first_hit_ticks = 4,
    .hit_ticks = 20,
    .cost = 4,
    .size = 1200, // collision radius 0.75 tiles
    .love_buildings = 1,
    .death_spawn = &ram_barbarian,
    .death_spawn_count = 2,
    .die_on_hit = 1,
    .charge_range = 5600,
    .charge_speed = 120,
    .charge_damage = 573,
};

// Rare - Dart Goblin (level 11)
pub const dart_goblin = UnitStats{
    .hp = 261,
    .damage = 156,
    .speed = 120,
    .range = 10400,
    .first_hit_ticks = 7,
    .hit_ticks = 16,
    .cost = 3,
    .size = 800, // collision radius 0.5 tiles
    .aggro_radius = 10400,
    .attack_air = 1,
    .projectile = 800,
};

// Rare - Flying Machine (level 11)
pub const flying_machine = UnitStats{
    .hp = 614,
    .damage = 171,
    .speed = 90,
    .range = 9600,
    .first_hit_ticks = 10,
    .hit_ticks = 22,
    .cost = 4,
    .size = 800, // collision radius 0.5 tiles
    .aggro_radius = 9600,
    .attack_air = 1,
    .fly = 1,
    .projectile = 800,
};

// Rare - Furnace (level 11)
pub const furnace = UnitStats{
    .hp = 727,
    .damage = 179,
    .speed = 60,
    .range = 9600,
    .first_hit_ticks = 10,
    .hit_ticks = 36,
    .cost = 4,
    .size = 1600, // collision radius 1.0 tiles
    .aggro_radius = 9600,
    .attack_air = 1,
    .projectile = 700,
    .spawn_unit = &fire_spirit,
    .spawn_every = 140,
};

// Rare - Ice Golem (level 11)
pub const ice_golem = UnitStats{
    .hp = 1315,
    .damage = 92,
    .speed = 45,
    .range = 1200,
    .first_hit_ticks = 20,
    .hit_ticks = 50,
    .cost = 2,
    .size = 1120, // collision radius 0.7 tiles
    .love_buildings = 1,
    .death_damage = 84,
    .death_radius = 3200,
    .death_slow = 40, // everything near is slowed for 2 s
};

// Rare - Mega Minion (level 11)
pub const mega_minion = UnitStats{
    .hp = 837,
    .damage = 312,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 8,
    .hit_ticks = 30,
    .cost = 3,
    .size = 960, // collision radius 0.6 tiles
    .attack_air = 1,
    .fly = 1,
    .projectile = 1000,
};

// Rare - Three Musketeers (level 11)
pub const three_musketeers = UnitStats{
    .hp = 883,
    .damage = 204,
    .speed = 60,
    .range = 9600,
    .first_hit_ticks = 14,
    .hit_ticks = 26,
    .cost = 9,
    .size = 800, // collision radius 0.5 tiles
    .count = 3,
    .aggro_radius = 9600,
    .attack_air = 1,
    .weight = 0,
    .projectile = 1000,
};

// Rare - Valkyrie (level 11)
pub const valkyrie = UnitStats{
    .hp = 1907,
    .damage = 266,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 2,
    .hit_ticks = 30,
    .cost = 4,
    .size = 800, // collision radius 0.5 tiles
    .splash = 3200,
};

// Rare - Wizard (level 11)
pub const wizard = UnitStats{
    .hp = 832,
    .damage = 281,
    .speed = 60,
    .range = 8800,
    .first_hit_ticks = 8,
    .hit_ticks = 28,
    .cost = 5,
    .size = 800, // collision radius 0.5 tiles
    .attack_air = 1,
    .projectile = 600,
    .splash = 2400,
};

// Epic - Balloon (level 11)
pub const balloon = UnitStats{
    .hp = 1679,
    .damage = 640,
    .speed = 60,
    .range = 160,
    .first_hit_ticks = 4,
    .hit_ticks = 40,
    .cost = 5,
    .fly = 1,
    .love_buildings = 1,
    .death_damage = 240,
    .death_radius = 2400, // the bomb is 3x3 tiles: radius 1.5 tile
    .death_delay = 60,
    .size = 480, // collision radius 0.3 tiles
};

// Epic - Bowler (level 11)
pub const bowler = UnitStats{
    .hp = 2081,
    .damage = 289,
    .speed = 45,
    .range = 6400,
    .first_hit_ticks = 10,
    .hit_ticks = 50,
    .cost = 5,
    .projectile = 170,
    // the boulder rolls THROUGH everything on its line (7 tiles from the bowler, 1.8 tiles radius, the wiki) and
    // shoves what it hits a little (1200 = 0.75 tile); heavy bodies (weight 3+) and buildings do not move
    .knockback = 1200,
    .shrapnel_range = 11200,
    .shrapnel_width = 2880,
    .weight = 2,
    .size = 1200, // collision radius 0.75 tiles
};

// Epic - Cannon Cart (level 11)
pub const cannon_cart = UnitStats{
    .hp = 1809,
    .damage = 212,
    .speed = 60,
    .range = 8800,
    .first_hit_ticks = 10,
    .hit_ticks = 18,
    .cost = 5,
    .size = 960, // collision radius 0.6 tiles
    .projectile = 1000,
    .half_form = &cannon_cart_building,
};

// the second form of the cannon cart (not a card): at half hp it drops its wheels and stands where it is, a
// building that keeps the hp it had and loses it steadily (hp / life_sec per second). Its picture is the
// cart's (jni.zig maps it back, a pointer to the cart here would be a dependency loop).
pub const cannon_cart_building = UnitStats{
    .hp = 904, // half of the cart: the health bar of the building
    .damage = 212,
    .range = 8800,
    .first_hit_ticks = 10,
    .hit_ticks = 18,
    .cost = 0,
    .projectile = 1000,
    .size = 1600,
    .fw = 2,
    .fh = 2,
    .is_building = 1,
    .weight = 2,
    .life_sec = 15,
};

// Epic - Dark Prince (level 11)
pub const dark_prince = UnitStats{
    .hp = 1200,
    .damage = 266,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 12,
    .hit_ticks = 28,
    .cost = 4,
    .size = 1200, // collision radius 0.75 tiles
    .splash = 1760,
    .shield = 256,
    .charge_range = 4800,
    .charge_speed = 120,
    .charge_damage = 532,
};

// Epic - Executioner (level 11)
pub const executioner = UnitStats{
    .hp = 1280,
    .damage = 168,
    .speed = 60,
    .range = 7200,
    .first_hit_ticks = 10,
    .hit_ticks = 18,
    .cost = 5,
    .size = 960, // collision radius 0.6 tiles
    .attack_air = 1,
    .projectile = 550,
    .boomerang = 1,
};

// Epic - Giant Skeleton (level 11)
pub const giant_skeleton = UnitStats{
    // a bomb on death, the same as the balloon's: 3x3 tiles, 3 s fuse
    .death_damage = 240,
    .death_radius = 2400,
    .death_delay = 60,
    .hp = 3361,
    .damage = 276,
    .speed = 60,
    .range = 1280,
    .first_hit_ticks = 6,
    .hit_ticks = 26,
    .cost = 6,
    .weight = 3,
    .size = 1600, // collision radius 1.0 tiles
};

// Epic - Golem (level 11)
pub const golem = UnitStats{
    .hp = 5120,
    .damage = 312,
    .speed = 45,
    .range = 1200,
    .first_hit_ticks = 20,
    .hit_ticks = 50,
    .cost = 8,
    .love_buildings = 1,
    .weight = 4,
    .size = 1200, // collision radius 0.75 tiles
};

// Epic - Guards (level 11)
pub const guards = UnitStats{
    .hp = 81,
    .damage = 117,
    .speed = 90,
    .range = 2560,
    .first_hit_ticks = 10,
    .hit_ticks = 20,
    .cost = 3,
    .size = 800, // collision radius 0.5 tiles
    .count = 3,
    .shield = 256,
};

// Epic - P.E.K.K.A. (level 11)
pub const pekka = UnitStats{
    .hp = 3760,
    .damage = 842,
    .speed = 45,
    .range = 1920,
    .first_hit_ticks = 10,
    .hit_ticks = 36,
    .cost = 7,
    .weight = 2,
    .size = 1200, // collision radius 0.75 tiles
};

// Epic - Prince (level 11)
pub const prince = UnitStats{
    .hp = 1920,
    .damage = 391,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 10,
    .hit_ticks = 28,
    .cost = 5,
    .size = 1040, // collision radius 0.65 tiles
    .charge_range = 3200,
    .charge_speed = 120,
    .charge_damage = 782,
};

// Epic - Witch (level 11)
pub const witch = UnitStats{
    .hp = 839,
    .damage = 135,
    .speed = 60,
    .range = 8800,
    .first_hit_ticks = 14,
    .hit_ticks = 22,
    .cost = 5,
    .size = 800, // collision radius 0.5 tiles
    .attack_air = 1,
    .projectile = 600,
    .splash = 2400,
    .spawn_unit = &skeletons,
    .spawn_count = 4, // four skeletons every 7 s, the first wave after 1 s
    .spawn_every = 140,
    .spawn_first = 20,
};

// Legendary - Bandit (level 11)
pub const bandit = UnitStats{
    .hp = 906,
    .damage = 194,
    .speed = 90,
    .range = 1200,
    .first_hit_ticks = 8,
    .hit_ticks = 20,
    .cost = 3,
    .size = 960, // collision radius 0.6 tiles
    .dash_min = 4800, // 3 tiles
    .dash_max = 9600, // 6 tiles
};

// Legendary - Electro Wizard (level 11)
pub const electro_wizard = UnitStats{
    .hp = 714,
    .damage = 115,
    .speed = 90,
    .range = 8000,
    .first_hit_ticks = 12,
    .hit_ticks = 36,
    .cost = 4,
    .size = 800, // collision radius 0.5 tiles
    .attack_air = 1,
    .stun = 10,
    .multi = 1,
    .spawn_damage = 115,
    .spawn_radius = 4000,
    .spawn_stun = 10,
};

// Legendary - Inferno Dragon (level 11)
pub const inferno_dragon = UnitStats{
    .hp = 1295,
    .damage = 35,
    .speed = 60,
    .range = 5600,
    .first_hit_ticks = 8,
    .hit_ticks = 8,
    .cost = 4,
    .size = 800, // collision radius 0.5 tiles
    .attack_air = 1,
    .fly = 1,
    .ramp_dmg2 = 120,
    .ramp_dmg3 = 422,
};

// Legendary - Lava Hound (level 11)
pub const lava_hound = UnitStats{
    .hp = 3581,
    .damage = 53,
    .speed = 45,
    .range = 5600,
    .first_hit_ticks = 20,
    .hit_ticks = 26,
    .cost = 7,
    .size = 1200, // collision radius 0.75 tiles
    .fly = 1,
    .love_buildings = 1,
    .weight = 3,
    .projectile = 400,
    .death_spawn = &lava_pup,
    .death_spawn_count = 6,
};

// Legendary - Lumberjack (level 11)
pub const lumberjack = UnitStats{
    .hp = 1282,
    .damage = 256,
    .speed = 120,
    .range = 1120,
    .first_hit_ticks = 8,
    .hit_ticks = 16,
    .cost = 4,
    .size = 800, // collision radius 0.5 tiles
    .death_rage = 110, // 5.5 s
};

// Legendary - Mega Knight (level 11)
pub const mega_knight = UnitStats{
    .hp = 3993,
    .damage = 268,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 10,
    .hit_ticks = 34,
    .cost = 7,
    .splash = 2080,
    .leap_ticks = 20,
    .leap_min = 4800,
    .weight = 2,
    .size = 1200, // collision radius 0.75 tiles
};

// Legendary - Miner (level 11)
pub const miner = UnitStats{
    .hp = 1210,
    .damage = 194,
    .speed = 90,
    .range = 1920,
    .first_hit_ticks = 10,
    .hit_ticks = 26,
    .cost = 3,
    .size = 800, // collision radius 0.5 tiles
    .dig_ticks = 20, // 1 s underground, placed anywhere
};

// Legendary - Night Witch (level 11)
pub const night_witch = UnitStats{
    .hp = 906,
    .damage = 314,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 15,
    .hit_ticks = 26,
    .cost = 4,
    .size = 800, // collision radius 0.5 tiles
    .spawn_unit = &bats,
    .spawn_count = 2, // two bats every 5 s, the first wave after 1 s, one more bat when she dies
    .spawn_every = 100,
    .spawn_first = 20,
    .death_spawn = &bats,
    .death_spawn_count = 1,
};

// Legendary - Princess (level 11)
pub const princess_stats = UnitStats{
    .hp = 261,
    .damage = 168,
    .speed = 60,
    .range = 14400,
    .first_hit_ticks = 6,
    .hit_ticks = 60,
    .cost = 3,
    .size = 800, // collision radius 0.5 tiles
    .aggro_radius = 14400,
    .attack_air = 1,
    .projectile = 600,
    .splash = 3200,
};

// Legendary - Sparky (level 11)
pub const sparky = UnitStats{
    .hp = 1451,
    .damage = 1331,
    .speed = 45,
    .range = 8000,
    .first_hit_ticks = 20,
    .hit_ticks = 80,
    .cost = 6,
    .projectile = 1400,
    .splash = 2880,
    .reset_on_stun = 1,
    .recoil = 1200, // the wiki: she is thrown back 0.75 tile by every shot
    .weight = 3,
    .size = 1600, // collision radius 1.0 tiles
};

// helper unit (not a card): lava_pup
pub const lava_pup = UnitStats{
    .hp = 217,
    .damage = 81,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 20,
    .hit_ticks = 34,
    .cost = 0,
    .size = 720, // collision radius 0.45 tiles
    .attack_air = 1,
    .fly = 1,
    .projectile = 500,
};

// helper unit (not a card): ram_barbarian
pub const ram_barbarian = UnitStats{
    .hp = 716,
    .damage = 192,
    .speed = 60,
    .range = 1120,
    .first_hit_ticks = 8,
    .hit_ticks = 26,
    .cost = 0,
    .size = 800, // collision radius 0.5 tiles
    .icon = &barbarians,
};

// helper unit (not a card): gang_spear_goblin
pub const gang_spear_goblin = UnitStats{
    .hp = 133,
    .damage = 81,
    .speed = 120,
    .range = 8000,
    .first_hit_ticks = 10,
    .hit_ticks = 34,
    .cost = 0,
    .size = 800, // collision radius 0.5 tiles
    .attack_air = 1,
    .weight = 0,
    .projectile = 500,
    .icon = &spear_goblins,
};

// ================================================================ update 9: the rest of the wiki roster
// Numbers are the wiki's level-11 ones. Ranges are tiles * 1600 (melee: Short 0.5 = 800, Medium 1.2 = 1920,
// Long 1.6 = 2560), hit speeds are seconds * 20 ticks. Helper stats (cost 0) are not cards: they are what a card
// spawns, shoots with or turns into; `icon` gives them the picture of their card.

// ---------------------------------------------------------------- Common
// Electro Spirit: jumps on the target and zaps up to 9 enemies around it, stunning each for 0.5 s
pub const electro_spirit = UnitStats{
    .hp = 215,
    .damage = 99,
    .speed = 120,
    .range = 4000,
    .first_hit_ticks = 10,
    .hit_ticks = 20,
    .cost = 1,
    .size = 640, // collision radius 0.4 tiles
    .attack_air = 1,
    .splash = 6400,
    .stun = 10,
    .suicide = 1,
    .chain = 9,
};

// Skeleton Dragons: two flying dragons with splash fire
pub const skeleton_dragons = UnitStats{
    .hp = 560,
    .damage = 161,
    .speed = 90,
    .range = 5600,
    .first_hit_ticks = 8,
    .hit_ticks = 40,
    .cost = 4,
    .size = 1440, // collision radius 0.9 tiles
    .count = 2,
    .attack_air = 1,
    .fly = 1,
    .projectile = 500,
    .splash = 2400,
};

// Royal Recruits: six shielded spearmen standing in one row across the lane
pub const royal_recruits = UnitStats{
    .hp = 547,
    .damage = 133,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 10,
    .hit_ticks = 26,
    .cost = 7,
    .size = 800, // collision radius 0.5 tiles
    .count = 6,
    .shield = 240,
    .spawn_line = 1,
};

// Berserker: a fast hitter, the shortest hit speed of all the troops (0.6 s)
pub const berserker = UnitStats{
    .hp = 896,
    .damage = 102,
    .speed = 90,
    .range = 1280,
    .first_hit_ticks = 4,
    .hit_ticks = 12,
    .cost = 2,
    .size = 800, // collision radius 0.5 tiles
};

// Firecracker: five sparks per shot: all of them hit close up, fewer and fewer from afar; the shot throws her back
pub const firecracker = UnitStats{
    .hp = 304,
    .damage = 64,
    .speed = 90,
    .range = 9600,
    .first_hit_ticks = 13,
    .hit_ticks = 60,
    .cost = 3,
    .size = 800, // collision radius 0.5 tiles
    .attack_air = 1,
    .projectile = 550,
    .pellets = 5,
    .pellet_full = 3200,
    .recoil = 800,
};

pub const rascal_girl = UnitStats{
    .hp = 261,
    .damage = 125,
    .speed = 60,
    .range = 8000,
    .first_hit_ticks = 8,
    .hit_ticks = 20,
    .cost = 0,
    .size = 800, // collision radius 0.5 tiles
    .attack_air = 1,
    .projectile = 800,
    .weight = 0,
    .icon = &spear_goblins, // not &rascals: the rascals point at her (a loop)
};

// Rascals: one tough boy with two girls with slings behind him
pub const rascals = UnitStats{
    .hp = 1868,
    .damage = 217,
    .speed = 60,
    .range = 1280,
    .first_hit_ticks = 10,
    .hit_ticks = 30,
    .cost = 5,
    .size = 1200, // collision radius 0.75 tiles
    .companion = &rascal_girl,
    .companion_count = 2,
};

// ---------------------------------------------------------------- Rare
// Royal Hogs: four hogs that jump the river and go for buildings
pub const royal_hogs = UnitStats{
    .hp = 837,
    .damage = 74,
    .speed = 120,
    .range = 1120,
    .first_hit_ticks = 8,
    .hit_ticks = 24,
    .cost = 5,
    .size = 960, // collision radius 0.6 tiles
    .count = 4,
    .can_jump = 1,
    .love_buildings = 1,
    .aggro_radius = 15200,
};

// Battle Healer: heals the troops round her for 200 when she lands and 100 per second while she is hitting
pub const battle_healer = UnitStats{
    .hp = 1920,
    .damage = 268,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 6,
    .hit_ticks = 40,
    .cost = 4,
    .size = 800, // collision radius 0.5 tiles
    .aura_heal = 25,
    .aura_radius = 4800,
    .aura_every = 5,
    .spawn_heal = 200,
};

// Zappies: three zappers, every hit stuns for 0.5 s
pub const zappies = UnitStats{
    .hp = 529,
    .damage = 117,
    .speed = 60,
    .range = 7200,
    .first_hit_ticks = 16,
    .hit_ticks = 44,
    .cost = 4,
    .size = 960, // collision radius 0.6 tiles
    .count = 3,
    .attack_air = 1,
    .projectile = 800,
    .stun = 10,
};

// Goblin Demolisher: lobs splash bombs at ground targets; at half hp he turns into a kamikaze that runs at buildings
pub const goblin_demolisher = UnitStats{
    .hp = 1300,
    .damage = 186,
    .speed = 60,
    .range = 8000,
    .first_hit_ticks = 10,
    .hit_ticks = 24,
    .cost = 4,
    .size = 960, // collision radius 0.6 tiles
    .projectile = 400,
    .splash = 2400,
    .half_form = &demolisher_kamikaze,
};

// the kamikaze form: very fast, burns 65 hp per second, blows up where it stops (404 in a 2.5 tile radius)
pub const demolisher_kamikaze = UnitStats{
    .hp = 650,
    .damage = 1,
    .speed = 120,
    .range = 800,
    .first_hit_ticks = 4,
    .hit_ticks = 10,
    .cost = 0,
    .size = 960, // collision radius 0.6 tiles
    .love_buildings = 1,
    .die_on_hit = 1,
    .death_damage = 404,
    .death_radius = 4000,
    .life_sec = 10,
    .aggro_radius = 15200,
    .icon = &goblins, // not &goblin_demolisher: that one points at this form (a loop)
};

// Heal Spirit: jumps, hurts a little and heals the friendly troops around the spot for 400
pub const heal_spirit = UnitStats{
    .hp = 215,
    .damage = 110,
    .speed = 120,
    .range = 4000,
    .first_hit_ticks = 10,
    .hit_ticks = 20,
    .cost = 1,
    .size = 640, // collision radius 0.4 tiles
    .attack_air = 1,
    .splash = 2400,
    .suicide = 1,
    .heal = 400,
    .heal_radius = 4000,
};

pub const bush_goblin = UnitStats{
    .hp = 304,
    .damage = 256,
    .speed = 60,
    .range = 1280,
    .first_hit_ticks = 8,
    .hit_ticks = 28,
    .cost = 0,
    .size = 800, // collision radius 0.5 tiles
    .weight = 0,
    .icon = &goblins,
};

// Suspicious Bush: invisible while it walks, goes for buildings, and pops into two goblins when it is hit or arrives
pub const suspicious_bush = UnitStats{
    .hp = 81,
    .damage = 1,
    .speed = 60,
    .range = 800,
    .first_hit_ticks = 4,
    .hit_ticks = 10,
    .cost = 2,
    .size = 800, // collision radius 0.5 tiles
    .stealth = 1,
    .love_buildings = 1,
    .die_on_hit = 1,
    .aggro_radius = 15200,
    .death_spawn = &bush_goblin,
    .death_spawn_count = 2,
};

pub const elixir_blob = UnitStats{
    .hp = 360,
    .damage = 64,
    .speed = 90,
    .range = 1280,
    .first_hit_ticks = 16,
    .hit_ticks = 22,
    .cost = 0,
    .size = 640, // collision radius 0.4 tiles
    .love_buildings = 1,
    .weight = 0,
    .icon = &golem, // the golem's picture: &elixir_golem would be a loop
};

pub const elixir_golemite = UnitStats{
    .hp = 762,
    .damage = 128,
    .speed = 60,
    .range = 1280,
    .first_hit_ticks = 16,
    .hit_ticks = 22,
    .cost = 0,
    .size = 800, // collision radius 0.5 tiles
    .love_buildings = 1,
    .death_spawn = &elixir_blob,
    .death_spawn_count = 2,
    .elixir_on_death = 1,
    .icon = &golem,
};

// Elixir Golem: splits in two golemites, each of them in two blobs; the opponent gets elixir for what dies
// (whole elixir only: 1 for the golem... 1 for each golemite, none for the blobs)
pub const elixir_golem = UnitStats{
    .hp = 1569,
    .damage = 253,
    .speed = 45,
    .range = 1280,
    .first_hit_ticks = 16,
    .hit_ticks = 22,
    .cost = 3,
    .love_buildings = 1,
    .size = 960, // collision radius 0.6 tiles
    .weight = 2,
    .death_spawn = &elixir_golemite,
    .death_spawn_count = 2,
    .elixir_on_death = 1,
};

// ---------------------------------------------------------------- Epic
// Rune Giant: enchants the 2 nearest friendly troops: every 3rd blow of theirs hits for 220 more
pub const rune_giant = UnitStats{
    .hp = 2662,
    .damage = 120,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 10,
    .hit_ticks = 30,
    .cost = 4,
    .love_buildings = 1,
    .size = 1200, // collision radius 0.75 tiles
    .weight = 3,
    .aggro_radius = 12000,
    .enchant_max = 2,
    .enchant_range = 13600,
    .enchant_bonus = 220,
};

// the spear goblins of the goblin giant's backpack (they shoot from his back and jump down when he dies) and of the goblin hut
pub const hut_spear_goblin = UnitStats{
    .hp = 133,
    .damage = 81,
    .speed = 120,
    .range = 8000,
    .first_hit_ticks = 10,
    .hit_ticks = 34,
    .cost = 0,
    .size = 800, // collision radius 0.5 tiles
    .attack_air = 1,
    .projectile = 500,
    .weight = 0,
    .icon = &spear_goblins,
};

// Goblin Giant: goes for buildings with two spear goblins on his back that keep shooting on their own
pub const goblin_giant = UnitStats{
    .hp = 3022,
    .damage = 176,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 16,
    .hit_ticks = 30,
    .cost = 6,
    .love_buildings = 1,
    .size = 1200, // collision radius 0.75 tiles
    .weight = 3,
    .aggro_radius = 12000,
    .rider = &hut_spear_goblin,
    .rider_count = 2,
    .death_spawn = &hut_spear_goblin,
    .death_spawn_count = 2,
};

// Hunter: a shotgun, ten pellets of 84: all of them close up, half of them at the far end of his range
pub const hunter = UnitStats{
    .hp = 885,
    .damage = 84,
    .speed = 60,
    .range = 6400,
    .first_hit_ticks = 14,
    .hit_ticks = 44,
    .cost = 4,
    .size = 960, // collision radius 0.6 tiles
    .attack_air = 1,
    .projectile = 550,
    .pellets = 10,
    .pellet_full = 3200,
};

// Electro Dragon: a lightning that jumps on through 3 targets, each stunned for 0.5 s
pub const electro_dragon = UnitStats{
    .hp = 1049,
    .damage = 192,
    .speed = 60,
    .range = 5600,
    .first_hit_ticks = 16,
    .hit_ticks = 46,
    .cost = 5,
    .size = 960, // collision radius 0.6 tiles
    .attack_air = 1,
    .fly = 1,
    .stun = 10,
    .chain_hits = 3,
    .chain_range = 4000,
};

// Wall Breakers: two kamikaze runners, 302 in a 1.5 tile radius where they blow up
pub const wall_breakers = UnitStats{
    .hp = 330,
    .damage = 1,
    .speed = 120,
    .range = 800,
    .first_hit_ticks = 4,
    .hit_ticks = 10,
    .cost = 2,
    .size = 640, // collision radius 0.4 tiles
    .count = 2,
    .love_buildings = 1,
    .die_on_hit = 1,
    .death_damage = 302,
    .death_radius = 2400,
    .aggro_radius = 15200,
    .weight = 0,
};

// Electro Giant: whoever hits him in melee takes 192 back and is stunned; a tower that shoots him takes 97 and is stunned
pub const electro_giant = UnitStats{
    .hp = 3952,
    .damage = 163,
    .speed = 45,
    .range = 1920,
    .first_hit_ticks = 20,
    .hit_ticks = 36,
    .cost = 7,
    .love_buildings = 1,
    .size = 1200, // collision radius 0.75 tiles
    .weight = 3,
    .aggro_radius = 12000,
    .reflect_dmg = 192,
    .reflect_tower = 97,
    .reflect_stun = 10,
};

// ---------------------------------------------------------------- Legendary
// the bola of the ram rider: 104, slows the troop it hits, never aims at towers
pub const ram_rider_bola = UnitStats{
    .damage = 104,
    .range = 8800,
    .first_hit_ticks = 8,
    .hit_ticks = 22,
    .cost = 0,
    .attack_air = 1,
    .projectile = 600,
    .slow = 40,
    .no_tower = 1,
};

// Ram Rider: the ram charges at buildings (double damage after a run-up), the rider on it throws a bola at troops
pub const ram_rider = UnitStats{
    .hp = 1766,
    .damage = 271,
    .speed = 60,
    .range = 1280,
    .first_hit_ticks = 12,
    .hit_ticks = 36,
    .cost = 5,
    .love_buildings = 1,
    .weight = 2,
    .size = 960, // collision radius 0.6 tiles
    .aggro_radius = 15200,
    .charge_range = 5600,
    .charge_speed = 120,
    .charge_damage = 542,
    .rider = &ram_rider_bola,
    .rider_count = 1,
};

// the egg of the phoenix: 240 hp, hatches into a new phoenix after 3.8 s (a ground target meanwhile)
pub const phoenix_reborn = UnitStats{
    .hp = 1052,
    .damage = 217,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 10,
    .hit_ticks = 20,
    .cost = 0,
    .size = 960, // collision radius 0.6 tiles
    .attack_air = 1,
    .fly = 1,
    .death_damage = 163,
    .death_radius = 2400,
    .icon = &baby_dragon, // a flyer's picture: &phoenix would be a loop through the egg
};

pub const phoenix_egg = UnitStats{
    .hp = 240,
    .cost = 0,
    .size = 800, // collision radius 0.5 tiles
    .love_buildings = 1,
    .weight = 0,
    .spawn_unit = &phoenix_reborn,
    .spawn_first = 76,
    .spawn_every = 76,
    .expire_spawn = 1,
    .icon = &baby_dragon,
};

// Phoenix: flies, dies in a fire (163 round her) and lays an egg that hatches into a phoenix that lays no more
pub const phoenix = UnitStats{
    .hp = 1052,
    .damage = 217,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 10,
    .hit_ticks = 20,
    .cost = 4,
    .size = 960, // collision radius 0.6 tiles
    .attack_air = 1,
    .fly = 1,
    .death_damage = 163,
    .death_radius = 2400,
    .death_spawn = &phoenix_egg,
    .death_spawn_count = 1,
};

// Royal Ghost: invisible 2 s after his last blow; invisible troops cannot be aimed at, not even by the towers
pub const royal_ghost = UnitStats{
    .hp = 1210,
    .damage = 261,
    .speed = 90,
    .range = 1920,
    .first_hit_ticks = 12,
    .hit_ticks = 36,
    .cost = 3,
    .size = 960, // collision radius 0.6 tiles
    .stealth = 1,
    .stealth_delay = 40,
};

// Magic Archer: the arrow does not stop at its target, it goes through everything on the line up to 11 tiles
pub const magic_archer = UnitStats{
    .hp = 529,
    .damage = 133,
    .speed = 60,
    .range = 11200,
    .first_hit_ticks = 14,
    .hit_ticks = 22,
    .cost = 4,
    .size = 960, // collision radius 0.6 tiles
    .attack_air = 1,
    .projectile = 1000,
    .shrapnel_range = 17600,
    .shrapnel_width = 800,
    .aggro_radius = 11200,
};

// Spirit Empress: 3 elixir = a swordswoman on the ground; with 6 elixir or more in hand she comes out on her dragon
pub const spirit_empress = UnitStats{
    .hp = 1121,
    .damage = 320,
    .speed = 90,
    .range = 1920,
    .first_hit_ticks = 6,
    .hit_ticks = 24,
    .cost = 3,
    .size = 800, // collision radius 0.5 tiles
    .alt_form = &spirit_empress_dragon,
};

pub const spirit_empress_dragon = UnitStats{
    .hp = 1121,
    .damage = 320,
    .speed = 60,
    .range = 8000,
    .first_hit_ticks = 12,
    .hit_ticks = 28,
    .cost = 6,
    .size = 800, // collision radius 0.5 tiles
    .attack_air = 1,
    .fly = 1,
    .projectile = 700,
    .icon = &baby_dragon, // &spirit_empress would be a loop
};

// the rocket of the goblin machine: 304 (152 on a tower) in a 1.5 tile radius, between 2.5 and 5 tiles away
pub const goblin_machine_rocket = UnitStats{
    .damage = 304,
    .tower_damage = 152,
    .range = 8000,
    .min_range = 4000,
    .first_hit_ticks = 30,
    .hit_ticks = 70,
    .cost = 0,
    .attack_air = 1,
    .projectile = 250,
    .splash = 2400,
};

// Goblin Machine: a fist for what is close, and a rocket launcher on its own timer for what is not
pub const goblin_machine = UnitStats{
    .hp = 2150,
    .damage = 212,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 10,
    .hit_ticks = 24,
    .cost = 5,
    .weight = 2,
    .size = 1200, // collision radius 0.75 tiles
    .rider = &goblin_machine_rocket,
    .rider_count = 1,
};

pub const cursed_hog = UnitStats{
    .hp = 629,
    .damage = 53,
    .speed = 120,
    .range = 1200,
    .first_hit_ticks = 5,
    .hit_ticks = 24,
    .cost = 0,
    .size = 960, // collision radius 0.6 tiles
    .can_jump = 1,
    .love_buildings = 1,
    .aggro_radius = 15200,
    .icon = &mother_witch,
};

// Mother Witch: what she hits is cursed for 5 s; if it dies meanwhile it comes back as a cursed hog on her side
pub const mother_witch = UnitStats{
    .hp = 529,
    .damage = 133,
    .speed = 60,
    .range = 8800,
    .first_hit_ticks = 6,
    .hit_ticks = 20,
    .cost = 4,
    .size = 800, // collision radius 0.5 tiles
    .attack_air = 1,
    .projectile = 600,
    .curse = 5,
};

// Fisherman: his hook pulls a ground troop 3.5..7 tiles away right up to him (not the heavy ones, not the flying ones)
pub const fisherman = UnitStats{
    .hp = 870,
    .damage = 194,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 2,
    .hit_ticks = 26,
    .cost = 3,
    .size = 800, // collision radius 0.5 tiles
    .hook_min = 5600,
    .hook_max = 11200,
    .hook_ticks = 26,
};

// Ronin: parries one melee blow in 3.5 s and hits the attacker back for double what it would have done
pub const ronin = UnitStats{
    .hp = 1779,
    .damage = 371,
    .speed = 90,
    .range = 1920,
    .first_hit_ticks = 8,
    .hit_ticks = 26,
    .cost = 5,
    .size = 800, // collision radius 0.5 tiles
    .parry_ticks = 70,
};

// ---------------------------------------------------------------- buildings (3 x 3 tiles; tesla, goblin drill 2 x 2)
// Mortar: lobs a 266 shell 3.5..11.5 tiles away at the ground, slowly; 3.5 s to build
pub const mortar = UnitStats{
    .hp = 1369,
    .damage = 266,
    .range = 18400,
    .min_range = 5600,
    .first_hit_ticks = 20,
    .hit_ticks = 100,
    .cost = 4,
    .projectile = 300,
    .splash = 3200,
    .size = 2400,
    .fw = 3,
    .fh = 3,
    .is_building = 1,
    .weight = 2,
    .life_sec = 30,
    .build_ticks = 70,
};

// Tesla: hides under the ground until an enemy is in range
pub const tesla = UnitStats{
    .hp = 1152,
    .damage = 220,
    .range = 8800,
    .first_hit_ticks = 10,
    .hit_ticks = 22,
    .cost = 4,
    .attack_air = 1,
    .size = 1600,
    .fw = 2,
    .fh = 2,
    .is_building = 1,
    .weight = 2,
    .life_sec = 25,
    .stealth = 1,
};

pub const goblin_brawler = UnitStats{
    .hp = 1080,
    .damage = 337,
    .speed = 90,
    .range = 1280,
    .first_hit_ticks = 4,
    .hit_ticks = 22,
    .cost = 0,
    .size = 800, // collision radius 0.5 tiles
    .icon = &goblins, // &goblin_cage would be a loop
};

// Goblin Cage: does not fight; when it falls or its time is up the goblin brawler inside is let out
pub const goblin_cage = UnitStats{
    .hp = 780,
    .cost = 4,
    .love_buildings = 1,
    .size = 2400,
    .fw = 3,
    .fh = 3,
    .is_building = 1,
    .weight = 2,
    .life_sec = 20,
    .death_spawn = &goblin_brawler,
    .death_spawn_count = 1,
};

// Goblin Hut: a spear goblin every 2.2 s, but only while an enemy is within 6 tiles
pub const goblin_hut = UnitStats{
    .hp = 1227,
    .cost = 4,
    .size = 2400,
    .fw = 3,
    .fh = 3,
    .is_building = 1,
    .weight = 2,
    .life_sec = 30,
    .spawn_unit = &hut_spear_goblin,
    .spawn_count = 1,
    .spawn_every = 44,
    .spawn_first = 10,
    .spawn_near = 9600,
};

// Tombstone: a skeleton every 4 s, four more when it falls
pub const tombstone = UnitStats{
    .hp = 528,
    .cost = 3,
    .size = 2400,
    .fw = 3,
    .fh = 3,
    .is_building = 1,
    .weight = 2,
    .life_sec = 30,
    .spawn_unit = &skeletons,
    .spawn_count = 1,
    .spawn_every = 80,
    .spawn_first = 20,
    .death_spawn = &skeletons,
    .death_spawn_count = 4,
};

// Bomb Tower: 222 splash at the ground; when it falls it leaves a bomb (222, 3 s)
pub const bomb_tower = UnitStats{
    .hp = 1356,
    .damage = 222,
    .range = 9600,
    .first_hit_ticks = 10,
    .hit_ticks = 36,
    .cost = 4,
    .projectile = 500,
    .splash = 2400,
    .size = 2400,
    .fw = 3,
    .fh = 3,
    .is_building = 1,
    .weight = 2,
    .life_sec = 30,
    .death_damage = 222,
    .death_radius = 2400,
    .death_delay = 60,
};

// Inferno Tower: the beam grows 43 -> 158 -> 847 per hit the longer it stays on one target; a stun starts it over
pub const inferno_tower = UnitStats{
    .hp = 1748,
    .damage = 43,
    .range = 9600,
    .first_hit_ticks = 8,
    .hit_ticks = 8,
    .cost = 5,
    .attack_air = 1,
    .size = 2400,
    .fw = 3,
    .fh = 3,
    .is_building = 1,
    .weight = 2,
    .life_sec = 30,
    .ramp_dmg2 = 158,
    .ramp_dmg3 = 847,
};

pub const hut_barbarian = UnitStats{
    .hp = 716,
    .damage = 192,
    .speed = 60,
    .range = 1120,
    .first_hit_ticks = 8,
    .hit_ticks = 26,
    .cost = 0,
    .size = 800, // collision radius 0.5 tiles
    .icon = &barbarians,
};

// Barbarian Hut: two barbarians every 15 s
pub const barbarian_hut = UnitStats{
    .hp = 1164,
    .cost = 6,
    .size = 2400,
    .fw = 3,
    .fh = 3,
    .is_building = 1,
    .weight = 2,
    .life_sec = 30,
    .spawn_unit = &hut_barbarian,
    .spawn_count = 2,
    .spawn_every = 300,
    .spawn_first = 20,
};

// Elixir Collector: 1 elixir every 13.75 s, 8 over its 110 s
pub const elixir_collector = UnitStats{
    .hp = 1070,
    .cost = 6,
    .size = 2400,
    .fw = 3,
    .fh = 3,
    .is_building = 1,
    .weight = 2,
    .life_sec = 110,
    .gen_elixir = 1,
    .spawn_every = 275,
};

// X-Bow: 61 a shot, five a second, 11.5 tiles at the ground; 3.5 s to build
pub const x_bow = UnitStats{
    .hp = 1600,
    .damage = 61,
    .range = 18400,
    .first_hit_ticks = 8,
    .hit_ticks = 8,
    .cost = 6,
    .projectile = 1000,
    .size = 2400,
    .fw = 3,
    .fh = 3,
    .is_building = 1,
    .weight = 2,
    .life_sec = 30,
    .build_ticks = 70,
};

pub const drill_goblin = UnitStats{
    .hp = 202,
    .damage = 120,
    .speed = 120,
    .range = 800,
    .first_hit_ticks = 8,
    .hit_ticks = 22,
    .cost = 0,
    .size = 800, // collision radius 0.5 tiles
    .weight = 0,
    .icon = &goblins,
};

// Goblin Drill: dug in anywhere on the field (hits what is round it for 84 and throws it back when it comes up),
// a goblin every 3 s, two more when it falls
pub const goblin_drill = UnitStats{
    .hp = 1313,
    .cost = 4,
    .size = 1600,
    .fw = 2,
    .fh = 2,
    .is_building = 1,
    .weight = 2,
    .life_sec = 16,
    .dig_ticks = 20,
    .spawn_damage = 84,
    .spawn_radius = 3200,
    .tower_damage = 26,
    .knockback = 1600,
    .spawn_unit = &drill_goblin,
    .spawn_count = 1,
    .spawn_every = 60,
    .spawn_first = 16,
    .death_spawn = &drill_goblin,
    .death_spawn_count = 2,
};

// ---- update 10: evolutions (same card, new trick) and heroes (card + one ability that fires by itself)
// hero helpers
pub const hero_turret = UnitStats{ .cost = 0, .hp = 700, .damage = 48, .range = 4800, .first_hit_ticks = 4, .hit_ticks = 5, .size = 480, .is_building = 1, .life_sec = 12, .icon = &cannon };
pub const tomb_queen = UnitStats{ .cost = 0, .hp = 1600, .damage = 160, .speed = 60, .range = 4800, .first_hit_ticks = 10, .hit_ticks = 24, .size = 600, .love_buildings = 1, .aggro_radius = 15200, .icon = &knight };
pub const knight_evolution = blk: { var s = knight; s.evo_of = &knight; s.evo_cycles = 2; s.idle_cut = 60; s.variant = 1; s.icon = null; break :blk s; };
pub const archers_evolution = blk: { var s = archers; s.evo_of = &archers; s.evo_cycles = 2; s.range += 1600; s.evo = EVO_ARCHERS; s.variant = 1; s.icon = null; break :blk s; };
pub const baby_dragon_evolution = blk: { var s = baby_dragon; s.evo_of = &baby_dragon; s.evo_cycles = 2; s.variant = 1; s.icon = null; break :blk s; };
pub const barbarians_evolution = blk: { var s = barbarians; s.evo_of = &barbarians; s.evo_cycles = 1; s.evo = EVO_BARBARIANS; s.variant = 1; s.icon = null; break :blk s; };
pub const bats_evolution = blk: { var s = bats; s.evo_of = &bats; s.evo_cycles = 2; s.hp = pct16(s.hp, 150); s.lifesteal = 100; s.variant = 1; s.icon = null; break :blk s; };
pub const battle_ram_evolution = blk: { var s = battle_ram; s.evo_of = &battle_ram; s.evo_cycles = 2; s.variant = 1; s.icon = null; break :blk s; };
pub const bomber_evolution = blk: { var s = bomber; s.evo_of = &bomber; s.evo_cycles = 2; s.evo = EVO_BOMBER; s.variant = 1; s.icon = null; break :blk s; };
pub const cannon_evolution = blk: { var s = cannon; s.evo_of = &cannon; s.evo_cycles = 2; s.evo = EVO_CANNON; s.variant = 1; s.icon = null; break :blk s; };
pub const dart_goblin_evolution = blk: { var s = dart_goblin; s.evo_of = &dart_goblin; s.evo_cycles = 2; s.evo = EVO_DART; s.variant = 1; s.icon = null; break :blk s; };
pub const electro_dragon_evolution = blk: { var s = electro_dragon; s.evo_of = &electro_dragon; s.evo_cycles = 1; s.chain_hits = 24; s.chain_range = 6400; s.variant = 1; s.icon = null; break :blk s; };
pub const electro_giant_evolution = blk: { var s = electro_giant; s.evo_of = &electro_giant; s.evo_cycles = 1; s.variant = 1; s.icon = null; break :blk s; };
pub const elite_barbarians_evolution = blk: { var s = elite_barbarians; s.evo_of = &elite_barbarians; s.evo_cycles = 1; s.evo = EVO_ELITE; s.variant = 1; s.icon = null; break :blk s; };
pub const executioner_evolution = blk: { var s = executioner; s.evo_of = &executioner; s.evo_cycles = 1; s.evo = EVO_EXECUTIONER; s.variant = 1; s.icon = null; break :blk s; };
pub const firecracker_evolution = blk: { var s = firecracker; s.evo_of = &firecracker; s.evo_cycles = 2; s.variant = 1; s.icon = null; break :blk s; };
pub const furnace_evolution = blk: { var s = furnace; s.evo_of = &furnace; s.evo_cycles = 2; s.evo = EVO_FURNACE; s.variant = 1; s.icon = null; break :blk s; };
pub const giant_evolution = blk: { var s = giant; s.evo_of = &giant; s.evo_cycles = 1; s.evo = EVO_GIANT; s.variant = 1; s.icon = null; break :blk s; };
pub const goblin_cage_evolution = blk: { var s = goblin_cage; s.evo_of = &goblin_cage; s.evo_cycles = 2; s.variant = 1; s.icon = null; break :blk s; };
pub const goblin_drill_evolution = blk: { var s = goblin_drill; s.evo_of = &goblin_drill; s.evo_cycles = 2; s.evo = EVO_DRILL; s.variant = 1; s.icon = null; break :blk s; };
pub const goblin_giant_evolution = blk: { var s = goblin_giant; s.evo_of = &goblin_giant; s.evo_cycles = 1; s.evo = EVO_GOBLIN_GIANT; s.variant = 1; s.icon = null; break :blk s; };
pub const hunter_evolution = blk: { var s = hunter; s.evo_of = &hunter; s.evo_cycles = 2; s.evo = EVO_HUNTER; s.variant = 1; s.icon = null; break :blk s; };
pub const ice_spirit_evolution = blk: { var s = ice_spirit; s.evo_of = &ice_spirit; s.evo_cycles = 2; s.splash += 800; s.evo = EVO_ICE_SPIRIT; s.variant = 1; s.icon = null; break :blk s; };
pub const inferno_dragon_evolution = blk: { var s = inferno_dragon; s.evo_of = &inferno_dragon; s.evo_cycles = 2; s.evo = EVO_INFERNO; s.variant = 1; s.icon = null; break :blk s; };
pub const lumberjack_evolution = blk: { var s = lumberjack; s.evo_of = &lumberjack; s.evo_cycles = 2; s.evo = EVO_LUMBER; s.variant = 1; s.icon = null; break :blk s; };
pub const mega_knight_evolution = blk: { var s = mega_knight; s.evo_of = &mega_knight; s.evo_cycles = 1; s.evo = EVO_MEGA_KNIGHT; s.variant = 1; s.icon = null; break :blk s; };
pub const minion_horde_evolution = blk: { var s = minion_horde; s.evo_of = &minion_horde; s.evo_cycles = 1; s.variant = 1; s.icon = null; break :blk s; };
pub const mortar_evolution = blk: { var s = mortar; s.evo_of = &mortar; s.evo_cycles = 2; s.evo = EVO_MORTAR; s.variant = 1; s.icon = null; break :blk s; };
pub const musketeer_evolution = blk: { var s = musketeer; s.evo_of = &musketeer; s.evo_cycles = 2; s.evo = EVO_MUSKETEER; s.variant = 1; s.icon = null; break :blk s; };
pub const pekka_evolution = blk: { var s = pekka; s.evo_of = &pekka; s.evo_cycles = 1; s.evo = EVO_PEKKA; s.variant = 1; s.icon = null; break :blk s; };
pub const princess_evolution = blk: { var s = princess_stats; s.evo_of = &princess_stats; s.evo_cycles = 2; s.evo = EVO_PRINCESS; s.variant = 1; s.icon = null; break :blk s; };
pub const royal_ghost_evolution = blk: { var s = royal_ghost; s.evo_of = &royal_ghost; s.evo_cycles = 2; s.evo = EVO_GHOST; s.variant = 1; s.icon = null; break :blk s; };
pub const royal_giant_evolution = blk: { var s = royal_giant; s.evo_of = &royal_giant; s.evo_cycles = 1; s.evo = EVO_ROYAL_GIANT; s.variant = 1; s.icon = null; break :blk s; };
pub const royal_hogs_evolution = blk: { var s = royal_hogs; s.evo_of = &royal_hogs; s.evo_cycles = 2; s.variant = 1; s.icon = null; break :blk s; };
pub const royal_recruits_evolution = blk: { var s = royal_recruits; s.evo_of = &royal_recruits; s.evo_cycles = 1; s.variant = 1; s.icon = null; break :blk s; };
pub const skeleton_army_evolution = blk: { var s = skeleton_army; s.evo_of = &skeleton_army; s.evo_cycles = 2; s.evo = EVO_GERRY; s.companion = &general_gerry; s.companion_count = 1; s.variant = 1; s.icon = null; break :blk s; };
pub const skeleton_barrel_evolution = blk: { var s = skeleton_barrel; s.evo_of = &skeleton_barrel; s.evo_cycles = 2; s.hp = pct16(s.hp, 125); s.evo = EVO_SKEL_BARREL; s.variant = 1; s.icon = null; break :blk s; };
pub const skeletons_evolution = blk: { var s = skeletons; s.evo_of = &skeletons; s.evo_cycles = 2; s.evo = EVO_SKELETONS; s.variant = 1; s.icon = null; break :blk s; };
pub const tesla_evolution = blk: { var s = tesla; s.evo_of = &tesla; s.evo_cycles = 2; s.evo = EVO_TESLA; s.variant = 1; s.icon = null; break :blk s; };
pub const valkyrie_evolution = blk: { var s = valkyrie; s.evo_of = &valkyrie; s.evo_cycles = 2; s.evo = EVO_VALKYRIE; s.variant = 1; s.icon = null; break :blk s; };
pub const wall_breakers_evolution = blk: { var s = wall_breakers; s.evo_of = &wall_breakers; s.evo_cycles = 2; s.death_spawn = &wall_runner; s.death_spawn_count = 1; s.variant = 1; s.icon = null; break :blk s; };
pub const witch_evolution = blk: { var s = witch; s.evo_of = &witch; s.evo_cycles = 1; s.evo = EVO_WITCH; s.variant = 1; s.icon = null; break :blk s; };
pub const wizard_evolution = blk: { var s = wizard; s.evo_of = &wizard; s.evo_cycles = 1; s.shield = pct16(s.hp, 25); s.evo = EVO_WIZARD; s.variant = 1; s.icon = null; break :blk s; };
// update 18: helpers of the evolutions (numbers: the wiki, level 11)
// the runner that comes out of a wall breaker's barrel
pub const wall_runner = UnitStats{ .cost = 0, .hp = 164, .damage = 1, .speed = 120, .range = 800, .first_hit_ticks = 4, .hit_ticks = 10, .size = 640, .love_buildings = 1, .die_on_hit = 1, .death_damage = 196, .death_radius = 2400, .aggro_radius = 15200, .weight = 0 };
// a royal ghost's souldier
pub const souldier = UnitStats{ .cost = 0, .hp = 81, .damage = 81, .speed = 90, .range = 1920, .first_hit_ticks = 12, .hit_ticks = 36, .size = 800, .icon = &royal_ghost };
// general gerry (a guard with a shield and a long spear) and the shadows his dead skeletons leave
pub const general_gerry = UnitStats{ .cost = 0, .hp = 81, .damage = 81, .speed = 90, .range = 2560, .first_hit_ticks = 10, .hit_ticks = 20, .size = 800, .shield = 81, .icon = &guards };
pub const skeleton_shadow = UnitStats{ .cost = 0, .hp = 65000, .damage = 81, .speed = 60, .range = 800, .first_hit_ticks = 10, .hit_ticks = 22, .size = 800, .weight = 0, .shadow = 1, .evo = EVO_SHADOW, .icon = &skeleton_army };
// the lumberjack's ghost: cannot be hit, 5.5 s
pub const lumberjack_ghost = blk: { var s = lumberjack; s.hp = 65000; s.death_rage = 0; s.shadow = 1; s.evo = EVO_LJ_GHOST; s.icon = &lumberjack; break :blk s; };

pub const zap_evolution = blk: { var s = zap; s.evo_of = &zap; s.evo_cycles = 2; s.evo = EVO_ZAP; s.variant = 1; s.icon = null; break :blk s; };
pub const knight_hero = blk: { var s = knight; s.ab_cost = 2; s.hero = 1;  s.variant = 2; s.icon = null; break :blk s; };
pub const giant_hero = blk: { var s = giant; s.ab_cost = 2; s.hero = 2;  s.variant = 2; s.icon = null; break :blk s; };
pub const mini_pekka_hero = blk: { var s = mini_pekka; s.ab_cost = 1; s.hero = 3;  s.variant = 2; s.icon = null; break :blk s; };
pub const musketeer_hero = blk: { var s = musketeer; s.ab_cost = 3; s.hero = 4;  s.variant = 2; s.icon = null; break :blk s; };
pub const ice_golem_hero = blk: { var s = ice_golem; s.ab_cost = 2; s.hero = 5;  s.variant = 2; s.icon = null; break :blk s; };
pub const wizard_hero = blk: { var s = wizard; s.ab_cost = 1; s.hero = 6;  s.variant = 2; s.icon = null; break :blk s; };
pub const goblins_hero = blk: { var s = goblins; s.ab_cost = 1; s.hero = HERO_GOBLINS; s.variant = 2; s.icon = null; break :blk s; };
pub const mega_minion_hero = blk: { var s = mega_minion; s.ab_cost = 2; s.hero = 8;  s.variant = 2; s.icon = null; break :blk s; };
pub const magic_archer_hero = blk: { var s = magic_archer; s.ab_cost = 2; s.hero = 9;  s.variant = 2; s.icon = null; break :blk s; };
pub const balloon_hero = blk: { var s = balloon; s.ab_cost = 2; s.hero = 10;  s.variant = 2; s.icon = null; break :blk s; };
pub const bowler_hero = blk: { var s = bowler; s.ab_cost = 2; s.hero = 11;  s.variant = 2; s.icon = null; break :blk s; };
pub const dark_prince_hero = blk: { var s = dark_prince; s.ab_cost = 3; s.hero = 12;  s.variant = 2; s.icon = null; break :blk s; };
pub const tombstone_hero = blk: { var s = tombstone; s.ab_cost = 5; s.hero = 13;  s.variant = 2; s.icon = null; break :blk s; };
pub const berserker_hero = blk: { var s = berserker; s.ab_cost = 3; s.hero = 14;  s.variant = 2; s.icon = null; break :blk s; };
pub const valkyrie_hero = blk: { var s = valkyrie; s.ab_cost = 3; s.hero = 15;  s.variant = 2; s.icon = null; break :blk s; };
pub const electro_wizard_hero = blk: { var s = electro_wizard; s.ab_cost = 1; s.hero = 16;  s.variant = 2; s.icon = null; break :blk s; };
pub const ice_wizard_hero = blk: { var s = ice_wizard; s.ab_cost = 1; s.hero = 17;  s.variant = 2; s.icon = null; break :blk s; };

// Epic - Barbarian Barrel (level 11): rolls 4.5 tiles, 2.6 wide, then a barbarian comes out of it. Hero form:
// the barbarian can roll the barrel a second time (ability 18) and heals half of the damage it does
pub const barrel_barbarian = UnitStats{ .cost = 0, .hp = 716, .damage = 192, .speed = 60, .range = 800, .first_hit_ticks = 8, .hit_ticks = 26, .size = 800, .icon = &barbarians };
pub const barrel_barbarian_hero = blk: { var s = barrel_barbarian; s.hero = 18; s.ab_cost = 1; s.variant = 2; break :blk s; };
pub const barbarian_barrel = UnitStats{ .cost = 2, .damage = 232, .tower_damage = 116, .splash = 2080, .roll = 7200, .is_spell = 1, .companion = &barrel_barbarian, .companion_count = 1 };
pub const barbarian_barrel_hero = blk: { var s = barbarian_barrel; s.ab_cost = 1; s.companion = &barrel_barbarian_hero; s.variant = 2; break :blk s; };

// ---------------------------------------------------------------- update 13: champions (wiki, level 11)
// A champion has ONE ability and the player fires it with a button: net.zig puts a command in the log, it lands
// 20 ticks later (the same delay as a card), then core.useAbility works it. The elixir of the ability is taken
// when it lands. Only one champion per deck (server.zig checks that).
pub const CH_QUEEN: u8 = 1;
pub const CH_KING: u8 = 2;
pub const CH_GOLD: u8 = 3;
pub const CH_MONK: u8 = 4;
pub const CH_MINER: u8 = 5;
pub const CH_BOSS: u8 = 6;
pub const CH_PRINCE: u8 = 7;
pub const CH_GOBLINSTEIN: u8 = 8;
// command cell: a command with x = ab_x is "press the ability of this champion", not a card on a cell
pub const ab_x: u8 = 255;

// Archer Queen, 5 elixir. 1000 hp, 225 damage every 1.2 s, range 5, medium speed. Cloaking Cape (1 elixir): 3.5 s
// invisible (nothing can aim at her, not even the towers), +200% damage per second = a hit every 0.4 s.
// Cooldown 11 s.
pub const queen_cloak_ticks: u16 = 70;
pub const queen_cloak_hit: u8 = 8;
pub const archer_queen = UnitStats{
    .hp = 1000,
    .damage = 225,
    .speed = 60,
    .range = 8000,
    .first_hit_ticks = 10,
    .hit_ticks = 24,
    .cost = 5,
    .size = 800, // collision radius 0.5 tiles
    .attack_air = 1,
    .projectile = 600,
    .champ = CH_QUEEN,
    .ab_cost = 1,
    .ab_cooldown = 220,
};

// Skeleton King, 4 elixir. 2298 hp, 204 area damage every 1.6 s, melee, medium speed. Soul Summoning (2 elixir):
// every troop that dies while he is on the arena gives him a soul (20 at most); the ability brings out one
// skeleton per soul, 6 at least. Cooldown 20 s. (The wiki gives no delay for it.)
pub const king_souls_min: u8 = 6;
pub const king_souls_max: u8 = 20;
// Golden Knight, 4 elixir. 1799 hp, 161 damage every 0.9 s, melee, medium speed (the page I found says medium).
// Dashing Dash (1 elixir): he dashes from enemy to enemy, up to 10 different ground ones, each at most 6 tiles from the
// last place, 310 damage each, and cannot be hurt while he does it (a dash every 4 ticks). Cooldown 8 s.
pub const gold_dash_ticks: u16 = 4;
pub const gold_dash_range: i64 = 9600;
pub const gold_dash_dmg: u16 = 310;
pub const golden_knight = UnitStats{
    .hp = 1799,
    .damage = 161,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 8,
    .hit_ticks = 18,
    .cost = 4,
    .size = 800, // collision radius 0.5 tiles
    .champ = CH_GOLD,
    .ab_cost = 1,
    .ab_cooldown = 160,
};

// Monk, 5 elixir. 2214 hp, hits every 0.8 s (first one after 0.2 s), 140 damage; every 3rd blow is the combo: 422 and a
// push. Pensive Protection (1 elixir): 1 s after the press (the wiki's activation delay) he guards for 4 s: damage taken
// is cut by 65% and every shot that FLIES at him (a tower's arrow, a ranged troop's projectile) is thrown back at
// whoever fired it; a flying spell that lands within 2 tiles of him goes to the closest crown tower of its caster.
// Cooldown 17 s after it ends. What does not fly (melee, rolling, instant spells) is not reflected, only cut.
pub const monk_delay_ticks: u8 = 20;
pub const monk_guard_ticks: u16 = 80;
pub const monk_combo_dmg: u16 = 422;
pub const monk = UnitStats{
    .hp = 2214,
    .damage = 140,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 4,
    .hit_ticks = 16,
    .cost = 5,
    .size = 900, // collision radius 0.56 tiles
    .weight = 2,
    .champ = CH_MONK,
    .ab_cost = 1,
    .ab_cooldown = 440, // 1 s + 4 s + 17 s
};

// Mighty Miner, 4 elixir. 2250 hp, melee 1.6 tiles, a blow every 0.4 s, medium speed. The damage grows on one target:
// 40, then 200 after 2.25 s, then 400 after another 2.25 s (it starts again on a new target).
// Explosive Escape (1 elixir): 1 s after the press (the wiki's delay) he drops a bomb where he stands (334 damage, a 1.8
// tile push, ground and air, it goes off 1 s later) and digs to the mirror place across the arena (about 0.5 s, nothing
// can hurt him meanwhile). Cooldown 13 s after it ends. The bomb radius is not on the wiki: 2 tiles.
pub const miner_delay_ticks: u8 = 20;
pub const miner_dig_ticks: u16 = 10;
pub const mighty_miner = UnitStats{
    .hp = 2250,
    .damage = 40,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 8,
    .hit_ticks = 8,
    .cost = 4,
    .size = 900, // collision radius 0.56 tiles
    .weight = 2,
    .ramp_dmg2 = 200,
    .ramp_dmg3 = 400,
    .ramp_stage_ticks = 45,
    .champ = CH_MINER,
    .ab_cost = 1,
    .ab_cooldown = 290, // 1 s + 0.5 s + 13 s
};

// Boss Bandit, 6 elixir. 2803 hp, 268 damage every 1.2 s, melee 0.8 tiles, fast. Dashes like the bandit onto a ground enemy
// 3.5 - 6 tiles away for a double blow (537). Getaway Grenade (1 elixir): 1 s after the press (the wiki's delay) she is
// invisible for 1 s and then jumps 6 tiles back towards her own side. Only when she is at half hp or less; no other
// cooldown (3 s here so that two presses do not overlap).
pub const boss_delay_ticks: u8 = 20;
pub const boss_hide_ticks: u16 = 20;
pub const boss_bandit = UnitStats{
    .hp = 2803,
    .damage = 268,
    .speed = 90,
    .range = 1280,
    .first_hit_ticks = 10,
    .hit_ticks = 24,
    .cost = 6,
    .size = 1000, // collision radius 0.625 tiles
    .weight = 2,
    .dash_min = 5600, // 3.5 tiles
    .dash_max = 9600, // 6 tiles
    .champ = CH_BOSS,
    .ab_cost = 1,
    .ab_cooldown = 60,
};

pub const skeleton_king = UnitStats{
    .hp = 2298,
    .damage = 204,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 12,
    .hit_ticks = 32,
    .cost = 4,
    .size = 1000, // collision radius 0.625 tiles
    .splash = 2400,
    .weight = 2,
    .champ = CH_KING,
    .ab_cost = 2,
    .ab_cooldown = 400,
};

// Little Prince, 3 elixir. 698 hp, range 5.5 tiles, air and ground, medium speed. He shoots faster the longer he stands
// still: 104 a shot every 1.2 s, after 3 shots every 0.6 s, after 3 more every 0.4 s (the first shot comes after 0.4 s);
// a step starts him over. Royal Rescue (3 elixir, 30 s cooldown): 1 s after the press (0.944 s on the wiki) Guardienne
// charges 4 tiles straight ahead of him, 256 damage and a 2.5 tile push to every ground troop and building she meets, and
// stays as a fighter (1600 hp, 217 damage every 1.2 s, melee). The sweet spot of the push (0 - 2 tiles) is not done:
// everything is pushed the same.
pub const prince_delay_ticks: u8 = 19;
pub const prince_dash_len: i64 = 6400;
pub const prince_dash_half: i64 = 1600;
pub const prince_dash_dmg: u16 = 256;
pub const prince_push: u16 = 4000;
pub const guardienne = UnitStats{
    .cost = 0,
    .hp = 1600,
    .damage = 217,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 10,
    .hit_ticks = 24,
    .size = 800,
    .icon = &little_prince,
};
pub const little_prince = UnitStats{
    .hp = 698,
    .damage = 104,
    .speed = 60,
    .range = 8800,
    .first_hit_ticks = 8,
    .hit_ticks = 24,
    .cost = 3,
    .size = 800, // collision radius 0.5 tiles
    .attack_air = 1,
    .projectile = 800,
    .champ = CH_PRINCE,
    .ab_cost = 3,
    .ab_cooldown = 600 + 19 + 10, // 30 s after the charge
};

// Goblinstein, 5 elixir: the Doctor (721 hp, 92 damage every 1.8 s, range 5.5, air and ground, every hit stuns 0.5 s) and
// the Monster (2240 hp, 128 damage every 1.5 s, melee, goes for buildings only). Lightning Link (2 elixir, ONE use since
// the balance update of 4/8/2026): 1 s after the press an electric link joins the Doctor and the Monster for 3.5 s and
// shocks everything (air and ground) within 2 tiles of the link every 0.5 s, 107 damage, 23 to a crown tower. If the
// Monster is dead the link goes to the antenna it dropped where it died.
pub const link_delay_ticks: u8 = 20;
pub const link_ticks: u16 = 70;
pub const link_pulse_ticks: u16 = 10;
pub const link_reach: i64 = 3200;
pub const link_dmg: u16 = 107;
pub const link_tower_dmg: u16 = 23;
pub const goblinstein_monster = UnitStats{
    .cost = 0,
    .hp = 2240,
    .damage = 128,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 16,
    .hit_ticks = 30,
    .size = 1100,
    .love_buildings = 1,
    .aggro_radius = 12000,
    .weight = 2,
    // no icon here: goblinstein points at this one, the picture is looked up in jni (cardOf)
};
pub const goblinstein = UnitStats{
    .hp = 721,
    .damage = 92,
    .speed = 60,
    .range = 8800,
    .first_hit_ticks = 10,
    .hit_ticks = 36,
    .cost = 5,
    .size = 800, // collision radius 0.5 tiles
    .attack_air = 1,
    .projectile = 1000,
    .stun = 10,
    .companion = &goblinstein_monster,
    .companion_count = 1,
    .champ = CH_GOBLINSTEIN,
    .ab_cost = 2,
    .ab_cooldown = 0,
};

// the banner the last goblin of a hero goblins card drops (Banner Brigade): stays 5 s, nothing aims at it; the button turns
// it into 2 goblins
pub const goblin_banner = UnitStats{ .cost = 0, .hp = 100, .size = 480, .is_building = 1, .life_sec = 5, .stealth = 1, .hero = HERO_GOBLINS, .icon = &goblins_hero };

// ---------------------------------------------------------------- update 19: the spells of the wiki (level 11)
// A spell that flies (projectile > 0) leaves the king tower and comes down where it was put; the rest go off at once.
// damage / tower_damage are per pulse, splash is the radius.

// Common - Arrows, 3 elixir: 3 volleys of 122 (towers 31), radius 3.5 tiles
pub const arrows_spell = UnitStats{ .cost = 3, .damage = 122, .tower_damage = 31, .splash = 5600, .projectile = 1100, .is_spell = 1, .spell = SP_VOLLEYS };
// Rare - Fireball, 4 elixir: 688 (towers 159), radius 2.5 tiles, pushes light troops back
pub const fireball_spell = UnitStats{ .cost = 4, .damage = 688, .tower_damage = 159, .splash = 4000, .knockback = 1600, .projectile = 600, .is_spell = 1 };
// Rare - Rocket, 6 elixir: 1484 (towers 371), radius 2 tiles, slow flight, pushes light troops back
pub const rocket_spell = UnitStats{ .cost = 6, .damage = 1484, .tower_damage = 371, .splash = 3200, .knockback = 1600, .projectile = 350, .is_spell = 1 };
// Common - Giant Snowball, 2 elixir: 179 (towers 45), radius 2.5 tiles, slows for 3 s and pushes back
pub const giant_snowball_spell = UnitStats{ .cost = 2, .damage = 179, .tower_damage = 45, .splash = 4000, .slow = 60, .knockback = 1600, .projectile = 700, .is_spell = 1 };
// Epic - Freeze, 4 elixir: 115 (towers 35), radius 3 tiles, everything in it is frozen for 4 s
pub const freeze_spell = UnitStats{ .cost = 4, .damage = 115, .tower_damage = 35, .splash = 4800, .stun = 80, .is_spell = 1 };
// Epic - Lightning, 6 elixir: the 3 strongest (troops, buildings, towers) in a radius of 3.5 tiles take 1057 (towers 286) and are stunned 0.5 s
pub const lightning_spell = UnitStats{ .cost = 6, .damage = 1057, .tower_damage = 286, .splash = 5600, .stun = 10, .is_spell = 1, .spell = SP_LIGHTNING };
// Epic - Poison, 4 elixir: 8 pulses of 92 (towers 22), one a second, radius 3.5 tiles, slows by 15%
pub const poison_spell = UnitStats{ .cost = 4, .damage = 92, .tower_damage = 22, .splash = 5600, .is_spell = 1, .spell = SP_POISON };
// Rare - Earthquake, 3 elixir: 3 pulses of 84 on the ground (towers 53, buildings 3.5 times 84), radius 3.5 tiles, slows by 50%
pub const earthquake_spell = UnitStats{ .cost = 3, .damage = 84, .tower_damage = 53, .splash = 5600, .is_spell = 1, .spell = SP_QUAKE };
// Epic - Tornado, 3 elixir: pulls the enemy to its middle for 1.05 s, 84 every 0.55 s (towers 29), radius 5.5 tiles
pub const tornado_spell = UnitStats{ .cost = 3, .damage = 84, .tower_damage = 29, .splash = 8800, .is_spell = 1, .spell = SP_TORNADO };
// Epic - Goblin Curse, 2 elixir: 6 pulses of 35 (towers 10), radius 3 tiles; what dies in it comes back as a goblin
pub const goblin_curse_spell = UnitStats{ .cost = 2, .damage = 35, .tower_damage = 10, .splash = 4800, .is_spell = 1, .spell = SP_CURSE };
// Epic - Vines, 3 elixir: after 0.9 s the 3 strongest in a radius of 2.5 tiles are held for 2.5 s and take 2 times 153
pub const vines_spell = UnitStats{ .cost = 3, .damage = 153, .tower_damage = 39, .splash = 4000, .stun = 50, .is_spell = 1, .spell = SP_VINES };
// Epic - Void, 5 elixir: 3 pulses over 4 s in a radius of 2.5 tiles: 696 on one target, 307 on 2 - 4, 153 on 5 or more
pub const void_card = UnitStats{ .cost = 5, .damage = 696, .tower_damage = 97, .splash = 4000, .is_spell = 1, .spell = SP_VOID };
// Legendary - Graveyard, 5 elixir: after 2.2 s a skeleton every 0.5 s for 9 s on the rim of a ring of 4 tiles
pub const graveyard_spell = UnitStats{ .cost = 5, .splash = 6400, .is_spell = 1, .spell = SP_GRAVEYARD };
// Epic - Goblin Barrel, 3 elixir: lands and 3 goblins come out of it, anywhere in the arena
pub const goblin_barrel_spell = UnitStats{ .cost = 3, .projectile = 700, .is_spell = 1, .companion = &goblins, .companion_count = 3 };
// Common - Royal Delivery, 3 elixir (own side only): the box lands after a moment, 437 in a radius of 3 tiles, and a royal recruit comes out
pub const royal_delivery_spell = UnitStats{ .cost = 3, .damage = 437, .splash = 4800, .tower_damage = 0, .is_spell = 1, .spell = SP_DELIVERY, .companion = &royal_recruits, .companion_count = 1 };
// Legendary - The Log, 2 elixir (own side only): rolls 10.1 tiles, 3.9 tiles wide, 268 (towers 35) and pushes the ground troops on its way
pub const log_spell = UnitStats{ .cost = 2, .damage = 268, .tower_damage = 35, .splash = 3120, .roll = 16160, .knockback = 1600, .is_spell = 1, .spell = SP_LOG };
// Epic - Clone, 3 elixir: duplicates the friendly troops in a radius of 3 tiles, each copy has 1 hp
pub const clone_spell = UnitStats{ .cost = 3, .splash = 4800, .is_spell = 1, .spell = SP_CLONE };
// Epic - Mirror: plays the card played last for 1 more elixir (the cost here is only the least it can be)
pub const mirror_spell = UnitStats{ .cost = 2, .is_spell = 1, .spell = SP_MIRROR };

pub const Kind = enum(u8) {
    hog_rider = 0x00,
    knight = 0x01,
    giant = 0x02,
    mini_pekka = 0x03,
    musketeer = 0x04,
    baby_dragon = 0x05,
    goblins = 0x06,
    skeleton_army = 0x07,
    zap = 0x08,
    cannon = 0x09,
    ice_wizard = 0x0A,
    archers = 0x0B,
    barbarians = 0x0C,
    bats = 0x0D,
    bomber = 0x0E,
    elite_barbarians = 0x0F,
    fire_spirit = 0x10,
    goblin_gang = 0x11,
    ice_spirit = 0x12,
    minion_horde = 0x13,
    minions = 0x14,
    royal_giant = 0x15,
    skeleton_barrel = 0x16,
    skeletons = 0x17,
    spear_goblins = 0x18,
    battle_ram = 0x19,
    dart_goblin = 0x1A,
    flying_machine = 0x1B,
    furnace = 0x1C,
    ice_golem = 0x1D,
    mega_minion = 0x1E,
    three_musketeers = 0x1F,
    valkyrie = 0x20,
    wizard = 0x21,
    balloon = 0x22,
    bowler = 0x23,
    cannon_cart = 0x24,
    dark_prince = 0x25,
    executioner = 0x26,
    giant_skeleton = 0x27,
    golem = 0x28,
    guards = 0x29,
    pekka = 0x2A,
    prince = 0x2B,
    witch = 0x2C,
    bandit = 0x2D,
    electro_wizard = 0x2E,
    inferno_dragon = 0x2F,
    lava_hound = 0x30,
    lumberjack = 0x31,
    mega_knight = 0x32,
    miner = 0x33,
    night_witch = 0x34,
    princess = 0x35,
    sparky = 0x36,
    rage = 0x37,
    electro_spirit = 0x38,
    skeleton_dragons = 0x39,
    royal_recruits = 0x3A,
    berserker = 0x3B,
    firecracker = 0x3C,
    rascals = 0x3D,
    royal_hogs = 0x3E,
    battle_healer = 0x3F,
    zappies = 0x40,
    goblin_demolisher = 0x41,
    heal_spirit = 0x42,
    suspicious_bush = 0x43,
    elixir_golem = 0x44,
    rune_giant = 0x45,
    goblin_giant = 0x46,
    hunter = 0x47,
    electro_dragon = 0x48,
    wall_breakers = 0x49,
    electro_giant = 0x4A,
    ram_rider = 0x4B,
    phoenix = 0x4C,
    royal_ghost = 0x4D,
    magic_archer = 0x4E,
    spirit_empress = 0x4F,
    goblin_machine = 0x50,
    mother_witch = 0x51,
    fisherman = 0x52,
    ronin = 0x53,
    mortar = 0x54,
    tesla = 0x55,
    goblin_cage = 0x56,
    goblin_hut = 0x57,
    tombstone = 0x58,
    bomb_tower = 0x59,
    inferno_tower = 0x5A,
    barbarian_hut = 0x5B,
    elixir_collector = 0x5C,
    x_bow = 0x5D,
    goblin_drill = 0x5E,
    knight_evolution = 0x5F,
    archers_evolution = 0x60,
    baby_dragon_evolution = 0x61,
    barbarians_evolution = 0x62,
    bats_evolution = 0x63,
    battle_ram_evolution = 0x64,
    bomber_evolution = 0x65,
    cannon_evolution = 0x66,
    dart_goblin_evolution = 0x67,
    electro_dragon_evolution = 0x68,
    electro_giant_evolution = 0x69,
    elite_barbarians_evolution = 0x6A,
    executioner_evolution = 0x6B,
    firecracker_evolution = 0x6C,
    furnace_evolution = 0x6D,
    giant_evolution = 0x6E,
    goblin_cage_evolution = 0x6F,
    goblin_drill_evolution = 0x70,
    goblin_giant_evolution = 0x71,
    hunter_evolution = 0x72,
    ice_spirit_evolution = 0x73,
    inferno_dragon_evolution = 0x74,
    lumberjack_evolution = 0x75,
    mega_knight_evolution = 0x76,
    minion_horde_evolution = 0x77,
    mortar_evolution = 0x78,
    musketeer_evolution = 0x79,
    pekka_evolution = 0x7A,
    princess_evolution = 0x7B,
    royal_ghost_evolution = 0x7C,
    royal_giant_evolution = 0x7D,
    royal_hogs_evolution = 0x7E,
    royal_recruits_evolution = 0x7F,
    skeleton_army_evolution = 0x80,
    skeleton_barrel_evolution = 0x81,
    skeletons_evolution = 0x82,
    tesla_evolution = 0x83,
    valkyrie_evolution = 0x84,
    wall_breakers_evolution = 0x85,
    witch_evolution = 0x86,
    wizard_evolution = 0x87,
    zap_evolution = 0x88,
    knight_hero = 0x89,
    giant_hero = 0x8A,
    mini_pekka_hero = 0x8B,
    musketeer_hero = 0x8C,
    ice_golem_hero = 0x8D,
    wizard_hero = 0x8E,
    goblins_hero = 0x8F,
    mega_minion_hero = 0x90,
    magic_archer_hero = 0x91,
    balloon_hero = 0x92,
    bowler_hero = 0x93,
    dark_prince_hero = 0x94,
    tombstone_hero = 0x95,
    berserker_hero = 0x96,
    valkyrie_hero = 0x97,
    electro_wizard_hero = 0x98,
    ice_wizard_hero = 0x99,
    barbarian_barrel = 0x9A,
    barbarian_barrel_hero = 0x9B,
    archer_queen = 0x9C,
    skeleton_king = 0x9D,
    golden_knight = 0x9E,
    monk = 0x9F,
    mighty_miner = 0xA0,
    boss_bandit = 0xA1,
    little_prince = 0xA2,
    goblinstein = 0xA3,
    arrows = 0xA4,
    fireball = 0xA5,
    rocket = 0xA6,
    giant_snowball = 0xA7,
    freeze = 0xA8,
    lightning = 0xA9,
    poison = 0xAA,
    earthquake = 0xAB,
    tornado = 0xAC,
    goblin_curse = 0xAD,
    vines = 0xAE,
    void_card = 0xAF,
    graveyard = 0xB0,
    goblin_barrel = 0xB1,
    royal_delivery = 0xB2,
    the_log = 0xB3,
    clone = 0xB4,
    mirror = 0xB5,
};

pub const UnitDef = struct { name: []const u8, alias: []const u8, stats: *const UnitStats };

pub const unit_defs = [_]UnitDef{
    .{ .name = "hog_rider", .alias = "h", .stats = &hog_rider },
    .{ .name = "knight", .alias = "k", .stats = &knight },
    .{ .name = "giant", .alias = "g", .stats = &giant },
    .{ .name = "mini_pekka", .alias = "mp", .stats = &mini_pekka },
    .{ .name = "musketeer", .alias = "m", .stats = &musketeer },
    .{ .name = "baby_dragon", .alias = "bd", .stats = &baby_dragon },
    .{ .name = "goblins", .alias = "gb", .stats = &goblins },
    .{ .name = "skeleton_army", .alias = "sa", .stats = &skeleton_army },
    .{ .name = "zap", .alias = "z", .stats = &zap },
    .{ .name = "cannon", .alias = "c", .stats = &cannon },
    .{ .name = "ice_wizard", .alias = "iw", .stats = &ice_wizard },
    .{ .name = "archers", .alias = "a", .stats = &archers },
    .{ .name = "barbarians", .alias = "b", .stats = &barbarians },
    .{ .name = "bats", .alias = "ba", .stats = &bats },
    .{ .name = "bomber", .alias = "bo", .stats = &bomber },
    .{ .name = "elite_barbarians", .alias = "eb", .stats = &elite_barbarians },
    .{ .name = "fire_spirit", .alias = "fs", .stats = &fire_spirit },
    .{ .name = "goblin_gang", .alias = "gg", .stats = &goblin_gang },
    .{ .name = "ice_spirit", .alias = "is", .stats = &ice_spirit },
    .{ .name = "minion_horde", .alias = "mh", .stats = &minion_horde },
    .{ .name = "minions", .alias = "mi", .stats = &minions },
    .{ .name = "royal_giant", .alias = "rg", .stats = &royal_giant },
    .{ .name = "skeleton_barrel", .alias = "sb", .stats = &skeleton_barrel },
    .{ .name = "skeletons", .alias = "s", .stats = &skeletons },
    .{ .name = "spear_goblins", .alias = "sg", .stats = &spear_goblins },
    .{ .name = "battle_ram", .alias = "br", .stats = &battle_ram },
    .{ .name = "dart_goblin", .alias = "dg", .stats = &dart_goblin },
    .{ .name = "flying_machine", .alias = "fm", .stats = &flying_machine },
    .{ .name = "furnace", .alias = "fu", .stats = &furnace },
    .{ .name = "ice_golem", .alias = "ig", .stats = &ice_golem },
    .{ .name = "mega_minion", .alias = "mm", .stats = &mega_minion },
    .{ .name = "three_musketeers", .alias = "tm", .stats = &three_musketeers },
    .{ .name = "valkyrie", .alias = "v", .stats = &valkyrie },
    .{ .name = "wizard", .alias = "w", .stats = &wizard },
    .{ .name = "balloon", .alias = "bal", .stats = &balloon },
    .{ .name = "bowler", .alias = "bow", .stats = &bowler },
    .{ .name = "cannon_cart", .alias = "cc", .stats = &cannon_cart },
    .{ .name = "dark_prince", .alias = "dp", .stats = &dark_prince },
    .{ .name = "executioner", .alias = "e", .stats = &executioner },
    .{ .name = "giant_skeleton", .alias = "gi", .stats = &giant_skeleton },
    .{ .name = "golem", .alias = "gol", .stats = &golem },
    .{ .name = "guards", .alias = "gu", .stats = &guards },
    .{ .name = "pekka", .alias = "p", .stats = &pekka },
    .{ .name = "prince", .alias = "pr", .stats = &prince },
    .{ .name = "witch", .alias = "wi", .stats = &witch },
    .{ .name = "bandit", .alias = "ban", .stats = &bandit },
    .{ .name = "electro_wizard", .alias = "ew", .stats = &electro_wizard },
    .{ .name = "inferno_dragon", .alias = "id", .stats = &inferno_dragon },
    .{ .name = "lava_hound", .alias = "lh", .stats = &lava_hound },
    .{ .name = "lumberjack", .alias = "l", .stats = &lumberjack },
    .{ .name = "mega_knight", .alias = "mk", .stats = &mega_knight },
    .{ .name = "miner", .alias = "min", .stats = &miner },
    .{ .name = "night_witch", .alias = "nw", .stats = &night_witch },
    .{ .name = "princess", .alias = "pri", .stats = &princess_stats },
    .{ .name = "sparky", .alias = "sp", .stats = &sparky },
    .{ .name = "rage", .alias = "ra", .stats = &rage_card },
    .{ .name = "electro_spirit", .alias = "es", .stats = &electro_spirit },
    .{ .name = "skeleton_dragons", .alias = "sd", .stats = &skeleton_dragons },
    .{ .name = "royal_recruits", .alias = "rr", .stats = &royal_recruits },
    .{ .name = "berserker", .alias = "bk", .stats = &berserker },
    .{ .name = "firecracker", .alias = "fc", .stats = &firecracker },
    .{ .name = "rascals", .alias = "rs", .stats = &rascals },
    .{ .name = "royal_hogs", .alias = "rh", .stats = &royal_hogs },
    .{ .name = "battle_healer", .alias = "bh", .stats = &battle_healer },
    .{ .name = "zappies", .alias = "zp", .stats = &zappies },
    .{ .name = "goblin_demolisher", .alias = "gd", .stats = &goblin_demolisher },
    .{ .name = "heal_spirit", .alias = "hs", .stats = &heal_spirit },
    .{ .name = "suspicious_bush", .alias = "sbu", .stats = &suspicious_bush },
    .{ .name = "elixir_golem", .alias = "eg", .stats = &elixir_golem },
    .{ .name = "rune_giant", .alias = "rug", .stats = &rune_giant },
    .{ .name = "goblin_giant", .alias = "ggi", .stats = &goblin_giant },
    .{ .name = "hunter", .alias = "hu", .stats = &hunter },
    .{ .name = "electro_dragon", .alias = "ed", .stats = &electro_dragon },
    .{ .name = "wall_breakers", .alias = "wb", .stats = &wall_breakers },
    .{ .name = "electro_giant", .alias = "egi", .stats = &electro_giant },
    .{ .name = "ram_rider", .alias = "rar", .stats = &ram_rider },
    .{ .name = "phoenix", .alias = "ph", .stats = &phoenix },
    .{ .name = "royal_ghost", .alias = "rgh", .stats = &royal_ghost },
    .{ .name = "magic_archer", .alias = "ma", .stats = &magic_archer },
    .{ .name = "spirit_empress", .alias = "se", .stats = &spirit_empress },
    .{ .name = "goblin_machine", .alias = "gm", .stats = &goblin_machine },
    .{ .name = "mother_witch", .alias = "mw", .stats = &mother_witch },
    .{ .name = "fisherman", .alias = "fi", .stats = &fisherman },
    .{ .name = "ronin", .alias = "ro", .stats = &ronin },
    .{ .name = "mortar", .alias = "mo", .stats = &mortar },
    .{ .name = "tesla", .alias = "te", .stats = &tesla },
    .{ .name = "goblin_cage", .alias = "gc", .stats = &goblin_cage },
    .{ .name = "goblin_hut", .alias = "gh", .stats = &goblin_hut },
    .{ .name = "tombstone", .alias = "to", .stats = &tombstone },
    .{ .name = "bomb_tower", .alias = "bt", .stats = &bomb_tower },
    .{ .name = "inferno_tower", .alias = "it", .stats = &inferno_tower },
    .{ .name = "barbarian_hut", .alias = "bha", .stats = &barbarian_hut },
    .{ .name = "elixir_collector", .alias = "ec", .stats = &elixir_collector },
    .{ .name = "x_bow", .alias = "xb", .stats = &x_bow },
    .{ .name = "goblin_drill", .alias = "gdr", .stats = &goblin_drill },
    .{ .name = "knight_evolution", .alias = "k_e", .stats = &knight_evolution },
    .{ .name = "archers_evolution", .alias = "a_e", .stats = &archers_evolution },
    .{ .name = "baby_dragon_evolution", .alias = "bd_e", .stats = &baby_dragon_evolution },
    .{ .name = "barbarians_evolution", .alias = "b_e", .stats = &barbarians_evolution },
    .{ .name = "bats_evolution", .alias = "ba_e", .stats = &bats_evolution },
    .{ .name = "battle_ram_evolution", .alias = "br_e", .stats = &battle_ram_evolution },
    .{ .name = "bomber_evolution", .alias = "bo_e", .stats = &bomber_evolution },
    .{ .name = "cannon_evolution", .alias = "c_e", .stats = &cannon_evolution },
    .{ .name = "dart_goblin_evolution", .alias = "dg_e", .stats = &dart_goblin_evolution },
    .{ .name = "electro_dragon_evolution", .alias = "ed_e", .stats = &electro_dragon_evolution },
    .{ .name = "electro_giant_evolution", .alias = "egi_e", .stats = &electro_giant_evolution },
    .{ .name = "elite_barbarians_evolution", .alias = "eb_e", .stats = &elite_barbarians_evolution },
    .{ .name = "executioner_evolution", .alias = "e_e", .stats = &executioner_evolution },
    .{ .name = "firecracker_evolution", .alias = "fc_e", .stats = &firecracker_evolution },
    .{ .name = "furnace_evolution", .alias = "fu_e", .stats = &furnace_evolution },
    .{ .name = "giant_evolution", .alias = "g_e", .stats = &giant_evolution },
    .{ .name = "goblin_cage_evolution", .alias = "gc_e", .stats = &goblin_cage_evolution },
    .{ .name = "goblin_drill_evolution", .alias = "gdr_e", .stats = &goblin_drill_evolution },
    .{ .name = "goblin_giant_evolution", .alias = "ggi_e", .stats = &goblin_giant_evolution },
    .{ .name = "hunter_evolution", .alias = "hu_e", .stats = &hunter_evolution },
    .{ .name = "ice_spirit_evolution", .alias = "is_e", .stats = &ice_spirit_evolution },
    .{ .name = "inferno_dragon_evolution", .alias = "id_e", .stats = &inferno_dragon_evolution },
    .{ .name = "lumberjack_evolution", .alias = "l_e", .stats = &lumberjack_evolution },
    .{ .name = "mega_knight_evolution", .alias = "mk_e", .stats = &mega_knight_evolution },
    .{ .name = "minion_horde_evolution", .alias = "mh_e", .stats = &minion_horde_evolution },
    .{ .name = "mortar_evolution", .alias = "mo_e", .stats = &mortar_evolution },
    .{ .name = "musketeer_evolution", .alias = "m_e", .stats = &musketeer_evolution },
    .{ .name = "pekka_evolution", .alias = "p_e", .stats = &pekka_evolution },
    .{ .name = "princess_evolution", .alias = "pri_e", .stats = &princess_evolution },
    .{ .name = "royal_ghost_evolution", .alias = "rgh_e", .stats = &royal_ghost_evolution },
    .{ .name = "royal_giant_evolution", .alias = "rg_e", .stats = &royal_giant_evolution },
    .{ .name = "royal_hogs_evolution", .alias = "rh_e", .stats = &royal_hogs_evolution },
    .{ .name = "royal_recruits_evolution", .alias = "rr_e", .stats = &royal_recruits_evolution },
    .{ .name = "skeleton_army_evolution", .alias = "sa_e", .stats = &skeleton_army_evolution },
    .{ .name = "skeleton_barrel_evolution", .alias = "sb_e", .stats = &skeleton_barrel_evolution },
    .{ .name = "skeletons_evolution", .alias = "s_e", .stats = &skeletons_evolution },
    .{ .name = "tesla_evolution", .alias = "te_e", .stats = &tesla_evolution },
    .{ .name = "valkyrie_evolution", .alias = "v_e", .stats = &valkyrie_evolution },
    .{ .name = "wall_breakers_evolution", .alias = "wb_e", .stats = &wall_breakers_evolution },
    .{ .name = "witch_evolution", .alias = "wi_e", .stats = &witch_evolution },
    .{ .name = "wizard_evolution", .alias = "w_e", .stats = &wizard_evolution },
    .{ .name = "zap_evolution", .alias = "z_e", .stats = &zap_evolution },
    .{ .name = "knight_hero", .alias = "k_h", .stats = &knight_hero },
    .{ .name = "giant_hero", .alias = "g_h", .stats = &giant_hero },
    .{ .name = "mini_pekka_hero", .alias = "mp_h", .stats = &mini_pekka_hero },
    .{ .name = "musketeer_hero", .alias = "m_h", .stats = &musketeer_hero },
    .{ .name = "ice_golem_hero", .alias = "ig_h", .stats = &ice_golem_hero },
    .{ .name = "wizard_hero", .alias = "w_h", .stats = &wizard_hero },
    .{ .name = "goblins_hero", .alias = "gb_h", .stats = &goblins_hero },
    .{ .name = "mega_minion_hero", .alias = "mm_h", .stats = &mega_minion_hero },
    .{ .name = "magic_archer_hero", .alias = "ma_h", .stats = &magic_archer_hero },
    .{ .name = "balloon_hero", .alias = "bal_h", .stats = &balloon_hero },
    .{ .name = "bowler_hero", .alias = "bow_h", .stats = &bowler_hero },
    .{ .name = "dark_prince_hero", .alias = "dp_h", .stats = &dark_prince_hero },
    .{ .name = "tombstone_hero", .alias = "to_h", .stats = &tombstone_hero },
    .{ .name = "berserker_hero", .alias = "bk_h", .stats = &berserker_hero },
    .{ .name = "valkyrie_hero", .alias = "v_h", .stats = &valkyrie_hero },
    .{ .name = "electro_wizard_hero", .alias = "ew_h", .stats = &electro_wizard_hero },
    .{ .name = "ice_wizard_hero", .alias = "iw_h", .stats = &ice_wizard_hero },
    .{ .name = "barbarian_barrel", .alias = "bbar", .stats = &barbarian_barrel },
    .{ .name = "barbarian_barrel_hero", .alias = "bbar_h", .stats = &barbarian_barrel_hero },
    .{ .name = "archer_queen", .alias = "aq", .stats = &archer_queen },
    .{ .name = "skeleton_king", .alias = "sk", .stats = &skeleton_king },
    .{ .name = "golden_knight", .alias = "gk", .stats = &golden_knight },
    .{ .name = "monk", .alias = "mnk", .stats = &monk },
    .{ .name = "mighty_miner", .alias = "mm2", .stats = &mighty_miner },
    .{ .name = "boss_bandit", .alias = "bb", .stats = &boss_bandit },
    .{ .name = "little_prince", .alias = "lp", .stats = &little_prince },
    .{ .name = "goblinstein", .alias = "gs", .stats = &goblinstein },
    .{ .name = "arrows", .alias = "ar", .stats = &arrows_spell },
    .{ .name = "fireball", .alias = "fb", .stats = &fireball_spell },
    .{ .name = "rocket", .alias = "rk", .stats = &rocket_spell },
    .{ .name = "giant_snowball", .alias = "gsn", .stats = &giant_snowball_spell },
    .{ .name = "freeze", .alias = "fz", .stats = &freeze_spell },
    .{ .name = "lightning", .alias = "li", .stats = &lightning_spell },
    .{ .name = "poison", .alias = "po", .stats = &poison_spell },
    .{ .name = "earthquake", .alias = "eq", .stats = &earthquake_spell },
    .{ .name = "tornado", .alias = "tor", .stats = &tornado_spell },
    .{ .name = "goblin_curse", .alias = "gcu", .stats = &goblin_curse_spell },
    .{ .name = "vines", .alias = "vi", .stats = &vines_spell },
    .{ .name = "void", .alias = "vo", .stats = &void_card },
    .{ .name = "graveyard", .alias = "gy", .stats = &graveyard_spell },
    .{ .name = "goblin_barrel", .alias = "gba", .stats = &goblin_barrel_spell },
    .{ .name = "royal_delivery", .alias = "rd", .stats = &royal_delivery_spell },
    .{ .name = "the_log", .alias = "log", .stats = &log_spell },
    .{ .name = "clone", .alias = "cl", .stats = &clone_spell },
    .{ .name = "mirror", .alias = "mi2", .stats = &mirror_spell },
};

pub var queue = [2][8]Kind{
    .{ .hog_rider, .knight, .musketeer, .goblins, .skeleton_army, .cannon, .zap, .ice_wizard },
    .{ .giant, .mini_pekka, .baby_dragon, .knight, .goblins, .skeleton_army, .zap, .cannon },
};

pub fn findDef(name: []const u8) ?Kind {
    for (unit_defs, 0..) |d, i| {
        if (std.mem.eql(u8, d.name, name) or std.mem.eql(u8, d.alias, name)) {
            const k: Kind = @fromBackingInt(@intCast(i));
            return k;
        }
    }
    return null;
}

pub const State = enum { walk, attack, stun, invulnerable, invisible };

pub const Unit = struct {
    stats: *const UnitStats,
    team: u8,
    x: u32,
    y: u32,
    prev_x: u32,
    prev_y: u32,
    hp: u16,
    state: State,
    stun_ticks: u8,
    atk_cd: u8,
    deploy: u8,
    slow_ticks: u8,
    id: u32,
    tgt_x: usize,
    tgt_y: usize,
    has_tgt: bool,
    shield: u16,
    dead_done: bool,
    jump_left: u8,
    jx: u32,
    jy: u32,
    spawn_cd: u16,
    charge_dist: u32,
    ramp_ticks: u16,
    ramp_key: usize,
    reset_cd: bool,
    // ticks left of the cooldown after its last hit: the next target does not make it hit sooner than hit speed allows
    cool: u8,
    fly_dx: i32,
    fly_dy: i32,
    leap_wind: u8,
    // short pause before a spirit's jump / the bandit's dash (it stands there, can be hit, then goes untouchable)
    pre_wind: u8,
    leap_fly: u8,
    leap_cool: u8,
    leap_x: u32,
    leap_y: u32,
    // knockback still to travel (world units), it is spent smoothly over several ticks
    kb_x: i32,
    kb_y: i32,
    // units per tick of the slide above (0 = the normal 400 of a knockback); a shove that replaces a jump is faster
    kb_rate: u16 = 0,
    // slowed by this percent instead of the usual 30 (poison 15, earthquake 50), 0 = the usual
    slow_pct: u8 = 0,
    // a goblin curse (not a mother witch's) is on this troop: it comes back as a goblin
    curse_goblin: bool = false,
    // a copy made by the Clone spell (it is not cloned again)
    clone: bool = false,
    rage: bool,
    // id of the unit this one has started hitting: it stays on it until it dies or leaves the aggro zone
    lock_id: u32,
    // ticks of rage still left after the unit has walked out of the rage zone
    rage_left: u8,
    // the swing is on (the wind-up before a hit): it lands even if the target stepped a little away meanwhile
    committed: bool,
    // ticks left in which this unit, having just been hitting its target, re-engages it a bit earlier when it runs
    // away: otherwise a chaser as fast as its prey stays just outside its reach for ever and never gets to hit
    pursuit: u8,
    // update 9
    rider_cd: u8 = 0,
    hide_ticks: u8 = 0,
    curse_ticks: u16 = 0,
    curse_team: u8 = 0,
    parry_cd: u8 = 0,
    hook_cd: u8 = 0,
    aura_cd: u8 = 0,
    ench_src: u32 = 0,
    ench_left: u16 = 0,
    ench_cnt: u8 = 0,
    ench_bonus: u16 = 0,
    ab_used: bool = false,
    ab_left: u16 = 0,
    // update 13 (champions): ticks until the button works again, souls the skeleton king has collected
    ab_cool: u16 = 0,
    souls: u8 = 0,
    // update 13: ticks before the ability starts (monk), dashes done and who was hit (golden knight)
    ab_delay: u8 = 0,
    dash_n: u8 = 0,
    dash_hit: [10]u32 = @splat(0),
    dmg_add_pct: u16 = 0,
    // update 12: state of the evolution mechanic (counters, cooldowns) and of the poison / refreeze put on this unit
    evo_a: u16 = 0,
    evo_n: u8 = 0,
    poison_lvl: u8 = 0,
    poison_hits: u8 = 0,
    refreeze: u8 = 0,
    refreeze_dmg: u16 = 0,
    // update 16: shots in a row without moving (little prince: the more, the faster he shoots); where the goblinstein's
    // antenna is (the monster's last place: the link ends there when the monster is dead)
    rapid: u8 = 0,
    ant_x: u32 = 0,
    ant_y: u32 = 0,
    ant_ok: bool = false,
    // update 18: the unit that made this one (witch -> her skeletons, general gerry -> his skeletons and shadows)
    owner: u32 = 0,

    pub fn init(stats: *const UnitStats, x: u32, y: u32, team: u8) Unit {
        return .{
            .stats = stats,
            .team = team,
            .x = x,
            .y = y,
            .prev_x = x,
            .prev_y = y,
            .hp = stats.hp,
            .state = if (stats.stealth == 1) .invisible else .walk,
            .stun_ticks = 0,
            .atk_cd = 0,
            .deploy = 0,
            .slow_ticks = 0,
            .id = 0,
            .tgt_x = 0,
            .tgt_y = 0,
            .has_tgt = false,
            .shield = stats.shield,
            .dead_done = false,
            .jump_left = 0,
            .jx = 0,
            .jy = 0,
            .spawn_cd = if (stats.spawn_first > 0) stats.spawn_first else stats.spawn_every,
            .charge_dist = 0,
            .ramp_ticks = 0,
            .ramp_key = 0,
            .reset_cd = false,
            .cool = 0,
            .fly_dx = 0,
            .fly_dy = 0,
            .leap_wind = 0,
            .pre_wind = 0,
            .leap_fly = 0,
            .leap_cool = 0,
            .leap_x = 0,
            .leap_y = 0,
            .kb_x = 0,
            .kb_y = 0,
            .rage = false,
            .lock_id = 0,
            .rage_left = 0,
            .committed = false,
            .pursuit = 0,
        };
    }

    pub fn screenPos(self: Unit, alpha: u32) [2]u32 {
        const a: i64 = alpha;
        const px = @as(i64, self.prev_x) + @divTrunc((@as(i64, self.x) - @as(i64, self.prev_x)) * a, 256);
        const py = @as(i64, self.prev_y) + @divTrunc((@as(i64, self.y) - @as(i64, self.prev_y)) * a, 256);
        return .{ @intCast(@divTrunc(px, units_tile)), @intCast(@divTrunc(py, units_tile)) };
    }
};

pub const field: [32][18]Cell = blk: {
    var f: [32][18]Cell = undefined;
    for (0..32) |row| {
        for (0..18) |col| {
            f[row][col] = .empty;
        }
    }
    for (0..6) |i| {
        f[0][i] = .nothing;
        f[0][i + 12] = .nothing;
        f[31][i] = .nothing;
        f[31][i + 12] = .nothing;
    }

    for (27..31) |row| {
        for (7..11) |col| {
            f[row][col] = .tower;
        }
    }
    for (1..5) |row| {
        for (7..11) |col| {
            f[row][col] = .tower;
        }
    }

    for (24..27) |row| {
        for (2..5) |col| {
            f[row][col] = .tower;
        }
        for (13..16) |col| {
            f[row][col] = .tower;
        }
    }
    for (5..8) |row| {
        for (2..5) |col| {
            f[row][col] = .tower;
        }
        for (13..16) |col| {
            f[row][col] = .tower;
        }
    }

    for (15..17) |row| {
        for (0..18) |col| {
            f[row][col] = .river;
        }
    }

    for (15..17) |row| {
        for (2..5) |col| {
            f[row][col] = .bridge;
        }
        for (13..16) |col| {
            f[row][col] = .bridge;
        }
    }

    break :blk f;
};

const TowerRect = struct { r0: usize, r1: usize, c0: usize, c1: usize };

const tower_rects = [6]TowerRect{
    .{ .r0 = 5, .r1 = 7, .c0 = 2, .c1 = 4 },
    .{ .r0 = 5, .r1 = 7, .c0 = 13, .c1 = 15 },
    .{ .r0 = 24, .r1 = 26, .c0 = 2, .c1 = 4 },
    .{ .r0 = 24, .r1 = 26, .c0 = 13, .c1 = 15 },
    .{ .r0 = 27, .r1 = 30, .c0 = 7, .c1 = 10 },
    .{ .r0 = 1, .r1 = 4, .c0 = 7, .c1 = 10 },
};

pub const tower_at: [32][18]i8 = blk: {
    var t: [32][18]i8 = undefined;
    for (0..32) |r| {
        for (0..18) |c| {
            t[r][c] = -1;
        }
    }
    for (tower_rects, 0..) |rc, i| {
        for (rc.r0..rc.r1 + 1) |r| {
            for (rc.c0..rc.c1 + 1) |c| {
                t[r][c] = @intCast(i);
            }
        }
    }
    break :blk t;
};

const enemy_bits: u8 = 0b100011;

pub fn bitSet(m: u8, i: usize) bool {
    return ((m >> @as(u3, @intCast(i))) & 1) == 1;
}

const Dist = [32][18]u16;

const dirs8 = [_][2]i32{
    .{ 1, 0 },  .{ -1, 0 }, .{ 0, 1 },  .{ 0, -1 },
    .{ 1, 1 },  .{ 1, -1 }, .{ -1, 1 }, .{ -1, -1 },
};

fn edgeOk(mask: u8, y: usize, x: usize, dy: i32, dx: i32, lo: usize, hi: usize) ?[2]usize {
    const ny = @as(i32, @intCast(y)) + dy;
    const nx = @as(i32, @intCast(x)) + dx;
    if (ny < 0 or ny >= 32 or nx < 0 or nx >= 18) return null;
    const uy: usize = @intCast(ny);
    const ux: usize = @intCast(nx);
    // the target cell, and for a diagonal step also the two cells it cuts across, must be walkable on this lane
    const cells = [3][2]usize{ .{ uy, ux }, .{ y, ux }, .{ uy, x } };
    const n: usize = if (dy != 0 and dx != 0) 3 else 1;
    for (cells[0..n]) |cell| {
        const t = tower_at[cell[0]][cell[1]];
        const ok = if (t >= 0) !bitSet(mask, @intCast(t)) else switch (field[cell[0]][cell[1]]) {
            .empty, .bridge => true,
            .river => cell[1] >= lo and cell[1] < hi,
            .tower, .nothing => false,
        };
        if (!ok) return null;
    }
    return .{ uy, ux };
}

fn buildDist(mask: u8, lo: usize, hi: usize, src: u8) Dist {
    @setEvalBranchQuota(2_000_000_000);
    const N = 32 * 18;
    var dist: Dist = undefined;
    var q: [N]u16 = undefined;
    var inq: [N]bool = undefined;
    var head: usize = 0;
    var len: usize = 0;

    for (0..32) |r| {
        for (0..18) |c| {
            dist[r][c] = std.math.maxInt(u16);
            inq[r * 18 + c] = false;
        }
    }
    for (0..32) |r| {
        for (0..18) |c| {
            const ti = tower_at[r][c];
            if (ti >= 0 and bitSet(src, @intCast(ti)) and bitSet(mask, @intCast(ti))) {
                dist[r][c] = 0;
                q[(head + len) % N] = @intCast(r * 18 + c);
                len += 1;
                inq[r * 18 + c] = true;
            }
        }
    }

    while (len > 0) {
        const cur: usize = q[head];
        head = (head + 1) % N;
        len -= 1;
        inq[cur] = false;
        const cy = cur / 18;
        const cx = cur % 18;
        for (dirs8) |d| {
            const nb = edgeOk(mask, cy, cx, d[0], d[1], lo, hi) orelse continue;
            const nd = dist[cy][cx] + (if (d[0] != 0 and d[1] != 0) @as(u16, 14) else 10);
            if (nd < dist[nb[0]][nb[1]]) {
                dist[nb[0]][nb[1]] = nd;
                const ni = nb[0] * 18 + nb[1];
                if (!inq[ni]) {
                    q[(head + len) % N] = @intCast(ni);
                    len += 1;
                    inq[ni] = true;
                }
            }
        }
    }
    return dist;
}

// [0]: the way to the nearest of ALL living enemy towers; [1]: only to the princess tower of the unit's own side
// and the king (the far princess tower is still an obstacle but not a goal): a unit keeps to the lane of its side
// and, when that princess tower is down, goes on to the king instead of crossing over to the other princess tower
const src_all: u8 = enemy_bits;
const src_side: u8 = 0b100001;

const tables_lane: [2][64]Dist = blk: {
    @setEvalBranchQuota(2_000_000_000);
    var t: [2][64]Dist = undefined;
    for (0..64) |m| {
        t[0][m] = buildDist(@intCast(m), 2, 5, src_all);
        t[1][m] = buildDist(@intCast(m), 2, 5, src_side);
    }
    break :blk t;
};

const tables_jump: [2][64]Dist = blk: {
    @setEvalBranchQuota(2_000_000_000);
    var t: [2][64]Dist = undefined;
    for (0..64) |m| {
        t[0][m] = buildDist(@intCast(m), 0, 18, src_all);
        t[1][m] = buildDist(@intCast(m), 0, 18, src_side);
    }
    break :blk t;
};

// ---------------------------------------------------------------- the trodden path
// one tile wide, along the princess towers' column of each lane, between the two princess towers (the bridge is part of it).
// Walking units with nothing to fight head for it and follow it; fighting always comes first.
const path_x = [2]u32{ 5600, 23200 };
const path_y_lo: u32 = 8;
const path_y_hi: u32 = 23;

fn lineClear(u: *const Unit, px: u32, py: u32) bool {
    const lx: i64 = @as(i64, px) - @as(i64, u.x);
    const ly: i64 = @as(i64, py) - @as(i64, u.y);
    const ld: i64 = @intCast(isqrt(@intCast(lx * lx + ly * ly)));
    const ln: i64 = @divTrunc(ld, 320) + 1;
    var li: i64 = 1;
    while (li <= ln) : (li += 1) {
        if (!walkable(u, @as(i64, u.x) + @divTrunc(lx * li, ln), @as(i64, u.y) + @divTrunc(ly * li, ln))) return false;
    }
    return true;
}

// `right`: the unit goes along the right lane (decided by frameFor, not by the half it stands on)
fn pathSteer(u: *const Unit, tx: *u32, ty: *u32, right: bool) void {
    const yc: u32 = u.y / units_tile;
    if (yc < path_y_lo or yc > path_y_hi) return;
    const px: u32 = if (right) path_x[1] else path_x[0];
    if (lineClear(u, px, ty.*)) tx.* = px;
}

fn nextStep(table: *const Dist, mask: u8, y: usize, x: usize, lo: usize, hi: usize) [2]usize {
    const here = table[y][x];
    if (here == std.math.maxInt(u16)) return .{ y, x };

    var best: [2]usize = .{ y, x };
    var best_total: u32 = std.math.maxInt(u32);
    for (dirs8) |d| {
        const nb = edgeOk(mask, y, x, d[0], d[1], lo, hi) orelse continue;
        const v = table[nb[0]][nb[1]];
        if (v == std.math.maxInt(u16)) continue;
        const total: u32 = @as(u32, v) + (if (d[0] != 0 and d[1] != 0) @as(u32, 14) else 10);
        if (total < best_total) {
            best_total = total;
            best = nb;
        }
    }
    return best;
}

fn isqrt(n: u64) u64 {
    if (n < 2) return n;
    var x: u64 = n;
    var y: u64 = (x + 1) / 2;
    while (y < x) {
        x = y;
        y = (x + n / x) / 2;
    }
    return x;
}

fn moveToward(u: *Unit, gx: u32, gy: u32) void {
    const dx: i64 = @as(i64, gx) - @as(i64, u.x);
    const dy: i64 = @as(i64, gy) - @as(i64, u.y);
    const d2: u64 = @intCast(dx * dx + dy * dy);
    const d: i64 = @intCast(isqrt(d2));
    var s: i64 = u.stats.speed;
    if (u.stats.charge_range > 0 and u.charge_dist >= u.stats.charge_range) s = u.stats.charge_speed;
    s = @divTrunc(s * speed_num, speed_den);
    if (u.slow_ticks > 0) s = @divTrunc(s * (if (u.slow_pct > 0) 100 - @as(i64, u.slow_pct) else 70), 100);
    if (u.rage) s = @divTrunc(s * 13, 10);
    if (u.stats.fly == 1) s = @divTrunc(s * fly_speed_num, fly_speed_den);
    const moved: u32 = @intCast(@min(d, s));
    u.charge_dist +|= moved;
    if (d <= s) {
        u.x = gx;
        u.y = gy;
        return;
    }
    u.x = @intCast(@as(i64, u.x) + @divTrunc(dx * s, d));
    u.y = @intCast(@as(i64, u.y) + @divTrunc(dy * s, d));
}

pub const Tower = struct {
    x: u32,
    y: u32,
    team: u8,
    hp: u32,
    max_hp: u32,
    half: i64,
    range: i64,
    period: u8,
    cooldown: u8,
    king: bool,
    shot_speed: u16,
    active: bool,
    warmup: u8,
    // frozen (stun) / slowed (attacks come slower), in ticks
    stun: u8 = 0,
    slow: u8 = 0,
};

const tower_damage: u16 = 109;

// the shooting zone of every tower is an oval measured from the tower wall (the unit's body radius is added):
// 4.5 tiles to the sides (along x), 7 tiles in length (along y)
const tower_zone_side: i64 = 7200;
const tower_zone_len: i64 = 11200;

fn princess(x: u32, y: u32, team: u8) Tower {
    return .{
        .x = x,
        .y = y,
        .team = team,
        .hp = 3052,
        .max_hp = 3052,
        .half = 2400,
        .range = 14400,
        .period = 16,
        .cooldown = 0,
        .king = false,
        .shot_speed = 600,
        .active = true,
        .warmup = 0,
    };
}

pub var towers = [_]Tower{
    princess(5600, 40800, 1),
    princess(23200, 40800, 1),
    princess(5600, 10400, 0),
    princess(23200, 10400, 0),
    .{ .x = 14400, .y = 4800, .team = 0, .hp = 4824, .max_hp = 4824, .half = 3200, .range = 12800, .period = 20, .cooldown = 0, .king = true, .shot_speed = 1000, .active = false, .warmup = king_warmup_ticks },
    .{ .x = 14400, .y = 46400, .team = 1, .hp = 4824, .max_hp = 4824, .half = 3200, .range = 12800, .period = 20, .cooldown = 0, .king = true, .shot_speed = 1000, .active = false, .warmup = king_warmup_ticks },
};

fn updateKings() void {
    for (&towers) |*k| {
        if (!k.king or k.active or k.hp == 0) continue;
        var wake = k.hp < k.max_hp;
        for (&towers) |*o| {
            if (o.team == k.team and !o.king and o.hp == 0) wake = true;
        }
        if (wake) k.active = true;
    }
}

fn collapse() void {
    for (&towers) |*k| {
        if (!k.king or k.hp != 0) continue;
        for (&towers) |*o| {
            if (o.team == k.team) {
                o.hp = 0;
            }
        }
    }
}

fn distSqToTower(x: u32, y: u32, t: *const Tower) i64 {
    const left: i64 = @as(i64, t.x) - t.half;
    const right: i64 = @as(i64, t.x) + t.half;
    const bottom: i64 = @as(i64, t.y) - t.half;
    const top: i64 = @as(i64, t.y) + t.half;
    const px = std.math.clamp(@as(i64, x), left, right);
    const py = std.math.clamp(@as(i64, y), bottom, top);
    const dx = @as(i64, x) - px;
    const dy = @as(i64, y) - py;
    return dx * dx + dy * dy;
}

// is a body of radius `pad` at (x, y) inside the oval zone of the tower
fn inTowerZone(x: u32, y: u32, t: *const Tower, pad: i64) bool {
    const left: i64 = @as(i64, t.x) - t.half;
    const right: i64 = @as(i64, t.x) + t.half;
    const bottom: i64 = @as(i64, t.y) - t.half;
    const top: i64 = @as(i64, t.y) + t.half;
    const dx = @as(i64, x) - std.math.clamp(@as(i64, x), left, right);
    const dy = @as(i64, y) - std.math.clamp(@as(i64, y), bottom, top);
    const rx: i64 = tower_zone_side + pad;
    const ry: i64 = tower_zone_len + pad;
    return dx * dx * ry * ry + dy * dy * rx * rx <= rx * rx * ry * ry;
}

fn towersAttack() void {
    for (&towers) |*t| {
        if (t.hp == 0) continue;
        const slowed = t.slow > 0;
        if (slowed) t.slow -= 1;
        if (t.stun > 0) {
            t.stun -= 1;
            continue;
        }
        if (!t.active) continue;
        if (t.warmup > 0) {
            t.warmup -= 1;
            continue;
        }
        if (t.cooldown > 0) {
            if (!slowed or tick_no % 10 < 7) t.cooldown -= 1;
            if (t.cooldown > 0 and tick_no % 10 < 3 and inRage(@as(i64, t.x), @as(i64, t.y), t.team)) t.cooldown -= 1;
            continue;
        }
        for (units[0..unit_count]) |*u| {
            if (u.hp == 0 or u.state == .invulnerable or hidden(u)) continue;
            if (t.team == u.team) continue;
            if (inTowerZone(u.x, u.y, t, @as(i64, u.stats.size))) {
                if (!fireShot(t.x, t.y, t.team, null, tower_damage, t.shot_speed, u, null, 0, t)) dealDamage(u, tower_damage);
                t.cooldown = t.period - 1;
                break;
            }
        }
    }
}

const Target = union(enum) { none, tower: *Tower, unit: *Unit };

const reach_tol: i64 = 400;

// chasing: a unit that has just been hitting a target (pursuit_ticks) starts its next swing when the target is
// at most chase_engage outside its plain reach; a swing that has begun lands while the target is at most
// swing_hold outside it (world units, a tile is 1600)
const chase_engage: i64 = 400;
const swing_hold: i64 = 1600;
const pursuit_ticks: u8 = 30;

fn canHit(a: *const UnitStats, b: *const UnitStats) bool {
    if (b.fly == 1 and a.attack_air == 0) return false;
    if (a.love_buildings == 1 and b.is_building == 0) return false;
    return true;
}

// buildings are rounded rectangles: footprint in tiles, corners rounded by box_corner
const box_corner: i64 = 480;

fn boxHalfX(s: *const UnitStats) i64 {
    return @as(i64, s.fw) * (units_tile / 2);
}

fn boxHalfY(s: *const UnitStats) i64 {
    return @as(i64, s.fh) * (units_tile / 2);
}

// how far a unit hits from its centre: big round walking bodies reach from their edge, not from the
// centre: the range stays what it was for a normal 500-sized unit, the extra body radius is added on top
fn attackReach(u: *const Unit) i64 {
    var r: i64 = u.stats.range;
    if (u.stats.is_building == 0 and u.stats.size > 800) r += @as(i64, u.stats.size) - 500;
    return r;
}

// squared distance to `o` if `o` is inside the hitting reach `r` of `u`, otherwise null
fn unitReachD2(u: *const Unit, o: *const Unit, r: i64) ?i64 {
    if (o.stats.is_building == 1) {
        // rounded rectangle: measure to its surface
        const cr = @min(box_corner, @min(boxHalfX(o.stats), boxHalfY(o.stats)));
        const hx = boxHalfX(o.stats) - cr;
        const hy = boxHalfY(o.stats) - cr;
        const bx = std.math.clamp(@as(i64, u.x), @as(i64, o.x) - hx, @as(i64, o.x) + hx);
        const by = std.math.clamp(@as(i64, u.y), @as(i64, o.y) - hy, @as(i64, o.y) + hy);
        const bdx = @as(i64, u.x) - bx;
        const bdy = @as(i64, u.y) - by;
        const d2 = bdx * bdx + bdy * bdy;
        const rb: i64 = r + cr;
        return if (d2 <= rb * rb) d2 else null;
    }
    const dx = @as(i64, u.x) - @as(i64, o.x);
    const dy = @as(i64, u.y) - @as(i64, o.y);
    const d2 = dx * dx + dy * dy;
    const rr: i64 = r + @as(i64, o.stats.size);
    return if (d2 <= rr * rr) d2 else null;
}

// the aggro zone is a circle around the unit
fn aggroD2(u: *const Unit, o: *const Unit) i64 {
    const dx = @as(i64, u.x) - @as(i64, o.x);
    const dy = @as(i64, u.y) - @as(i64, o.y);
    return dx * dx + dy * dy;
}

fn inAggro(u: *const Unit, o: *const Unit) bool {
    const a: i64 = u.stats.aggro_radius;
    return aggroD2(u, o) <= a * a;
}

fn pickTarget(u: *Unit) Target {
    var best: Target = .none;
    var best_d2: i64 = std.math.maxInt(i64);
    const r: i64 = attackReach(u);
    const mr: i64 = u.stats.min_range;
    for (&towers) |*t| {
        if (t.hp == 0 or t.team == u.team or u.stats.no_tower == 1) continue;
        const d2 = distSqToTower(u.x, u.y, t);
        if (d2 < mr * mr) continue;
        if (d2 <= r * r and d2 < best_d2) {
            best = .{ .tower = t };
            best_d2 = d2;
        }
    }
    for (units[0..unit_count]) |*o| {
        if (o == u or o.hp == 0 or o.team == u.team) continue;
        if (o.state == .invulnerable or hidden(o)) continue;
        if (!canHit(u.stats, o.stats)) continue;
        if (mr > 0 and aggroD2(u, o) < mr * mr) continue;
        if (unitReachD2(u, o, r)) |d2| {
            if (d2 < best_d2) {
                best = .{ .unit = o };
                best_d2 = d2;
            }
        }
    }
    return best;
}

fn findAggro(u: *Unit) ?*Unit {
    var best: ?*Unit = null;
    var best_d2: i64 = std.math.maxInt(i64);
    for (units[0..unit_count]) |*o| {
        if (o == u or o.hp == 0 or o.team == u.team) continue;
        if (o.state == .invulnerable or hidden(o)) continue;
        if (!canHit(u.stats, o.stats)) continue;
        if (!inAggro(u, o)) continue;
        const d2 = aggroD2(u, o);
        if (d2 < best_d2) {
            best = o;
            best_d2 = d2;
        }
    }
    return best;
}

// the unit `u` has started hitting: still the one to hit while it lives, can be hit and has not left the
// aggro zone (or the hitting reach) - one tick outside both and the lock is gone
fn lockedTarget(u: *const Unit) ?*Unit {
    for (units[0..unit_count]) |*o| {
        if (o.id != u.lock_id) continue;
        if (o.hp == 0 or o.team == u.team) return null;
        if (o.state == .invulnerable or hidden(o)) return null;
        if (!canHit(u.stats, o.stats)) return null;
        const lmr: i64 = u.stats.min_range;
        if (lmr > 0 and aggroD2(u, o) < lmr * lmr) return null;
        if (inAggro(u, o) or unitReachD2(u, o, attackReach(u)) != null) return o;
        return null;
    }
    return null;
}

const Area = struct { r: i64, dmg: u16, stun: u8 = 0, slow: u8 = 0, knock: i64 = 0 };

fn areaEffect(cx: i64, cy: i64, team: u8, a: Area, filter: ?*const UnitStats) void {
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team == team or o.state == .invulnerable) continue;
        if (filter) |f| {
            if (!canHit(f, o.stats)) continue;
        }
        var dx = @as(i64, o.x) - cx;
        var dy = @as(i64, o.y) - cy;
        const d2 = dx * dx + dy * dy;
        if (d2 > a.r * a.r) continue;
        dealDamage(o, a.dmg);
        if (a.stun > o.stun_ticks) o.stun_ticks = a.stun;
        if (a.slow > o.slow_ticks) o.slow_ticks = a.slow;
        if (a.knock > 0 and o.stats.is_building == 0 and o.stats.weight <= 2) {
            var d: i64 = @intCast(isqrt(@intCast(d2)));
            if (d == 0) {
                dx = 0;
                dy = if (team == 0) 1 else -1;
                d = 1;
            }
            // the push is spent over several ticks in tickUnit (400 units per tick)
            const total = @divTrunc(a.knock, 400) * 400;
            o.kb_x = @intCast(@divTrunc(dx * total, d));
            o.kb_y = @intCast(@divTrunc(dy * total, d));
            o.kb_rate = 0;
            o.state = .walk;
            o.has_tgt = false;
        }
    }
}

// from_id / from_tower: who fired it (a troop id, or the tower); the guarding monk sends the shot back to them.
// bounced: the shot has been thrown back once already (it is not bounced again)
pub const Shot = struct { ox: i64, oy: i64, x: i64, y: i64, tx: i64, ty: i64, speed: i64, team: u8, src: ?*const UnitStats, dmg: u16, unit_id: u32, tower: ?*Tower, from_id: u32 = 0, from_tower: ?*Tower = null, bounced: bool = false };

pub var shots: [64]Shot = undefined;
pub var shot_count: usize = 0;

fn fireShot(ox: u32, oy: u32, team: u8, src: ?*const UnitStats, dmg: u16, tpm: u16, tu: ?*Unit, tt: ?*Tower, from_id: u32, from_tower: ?*Tower) bool {
    if (shot_count >= shots.len) return false;
    var tx: i64 = 0;
    var ty: i64 = 0;
    var id: u32 = 0;
    if (tu) |o| {
        tx = o.x;
        ty = o.y;
        id = o.id;
    }
    if (tt) |t| {
        tx = t.x;
        ty = t.y;
    }
    shots[shot_count] = .{ .ox = ox, .oy = oy, .x = ox, .y = oy, .tx = tx, .ty = ty, .speed = @divTrunc(@as(i64, tpm) * 4, 3), .team = team, .src = src, .dmg = dmg, .unit_id = id, .tower = tt, .from_id = from_id, .from_tower = from_tower };
    shot_count += 1;
    return true;
}

// the shot throws the shooter back (sparky): slid away from the target over a few ticks (400 per tick, like a
// knockback) instead of jumping, so it is seen as a real recoil
fn recoilFrom(u: *Unit, tx: i64, ty: i64) void {
    const dx = @as(i64, u.x) - tx;
    const dy = @as(i64, u.y) - ty;
    const d: i64 = @intCast(isqrt(@intCast(dx * dx + dy * dy)));
    if (d == 0) return;
    const r: i64 = u.stats.recoil;
    u.kb_x = @intCast(@divTrunc(dx * r, d));
    u.kb_y = @intCast(@divTrunc(dy * r, d));
}

// a rolling boulder (bowler) shoves what it passes along its line; buildings and heavy bodies stay
fn knockAlong(o: *Unit, dx: i64, dy: i64, len: i64, amount: u16) void {
    if (len <= 0 or o.hp == 0 or o.stats.is_building == 1 or o.stats.weight > 2) return;
    const total: i64 = @divTrunc(@as(i64, amount), 400) * 400;
    o.kb_x = @intCast(@divTrunc(dx * total, len));
    o.kb_y = @intCast(@divTrunc(dy * total, len));
    o.kb_rate = 0;
    o.state = .walk;
    o.has_tgt = false;
}

// a shove that replaces a jump: the body is slid to (tx, ty) over `ticks` ticks (never slower than a knockback's 400 per
// tick), the way a knockback goes, instead of appearing there at once
// A shove carries the body over what is in its way (it is thrown, dug under, flung through the air): only the place
// where it comes down has to be walkable, so a target that is not is pulled back along the line until it is.
fn shoveTo(u: *Unit, tx_in: i64, ty_in: i64, ticks: i64) void {
    const fx = tx_in - @as(i64, u.x);
    const fy = ty_in - @as(i64, u.y);
    var k: i64 = 24;
    while (k > 0) : (k -= 1) {
        if (walkable(u, @as(i64, u.x) + @divTrunc(fx * k, 24), @as(i64, u.y) + @divTrunc(fy * k, 24))) break;
    }
    if (k == 0) return;
    const dx = @divTrunc(fx * k, 24);
    const dy = @divTrunc(fy * k, 24);
    if (dx == 0 and dy == 0) return;
    const len: i64 = @intCast(isqrt(@intCast(dx * dx + dy * dy)));
    u.kb_x = @intCast(dx);
    u.kb_y = @intCast(dy);
    u.kb_rate = @intCast(@min(@as(i64, 6000), @max(@as(i64, 400), @divTrunc(len + ticks - 1, @max(@as(i64, 1), ticks)))));
    u.has_tgt = false;
}

// one step of a shove: straight on, whatever the ground is, but not out of the arena
fn slide(u: *Unit, dx: i64, dy: i64) void {
    u.x = @intCast(std.math.clamp(@as(i64, u.x) + dx, 0, 18 * units_tile - 1));
    u.y = @intCast(std.math.clamp(@as(i64, u.y) + dy, 0, 32 * units_tile - 1));
}

// the slide of a knockback / shove: kb_rate units per tick (400 for a plain knockback). true while it goes on
fn stepKnock(u: *Unit) bool {
    if (u.kb_x == 0 and u.kb_y == 0) return false;
    const rate: i64 = if (u.kb_rate > 0) u.kb_rate else 400;
    const kx: i64 = u.kb_x;
    const ky: i64 = u.kb_y;
    const kl: i64 = @intCast(isqrt(@intCast(kx * kx + ky * ky)));
    const shove = u.kb_rate > 0;
    if (kl <= rate) {
        if (shove) slide(u, kx, ky) else nudge(u, kx, ky);
        u.kb_x = 0;
        u.kb_y = 0;
        u.kb_rate = 0;
    } else {
        const sx = @divTrunc(kx * rate, kl);
        const sy = @divTrunc(ky * rate, kl);
        if (shove) slide(u, sx, sy) else nudge(u, sx, sy);
        u.kb_x -= @as(i32, @intCast(sx));
        u.kb_y -= @as(i32, @intCast(sy));
    }
    u.state = .walk;
    return true;
}

// ---------------------------------------------------------------- the executioner's axe
pub const Axe = struct {
    owner: u32,
    team: u8,
    src: *const UnitStats,
    ox: i64,
    oy: i64,
    x: i64,
    y: i64,
    // direction, 1024 = 1
    dx: i64,
    dy: i64,
    far: i64,
    went: i64,
    // 0 out, 1 hangs, 2 back
    phase: u8,
    wait: u8,
    dmg: u16,
    hit_ids: [24]u32,
    hit_n: u8,
    hit_towers: u8,
    // evolved executioner: thrown from 2.5 tiles or closer, the way out also pushes back
    smash: bool,
};
pub var axes: [16]Axe = undefined;
pub var axe_count: usize = 0;

const axe_speed: i64 = 733; // 550 tiles per minute, like its shot
const axe_back_speed: i64 = 843; // 15% faster on the way home
const axe_over: i64 = 2560; // flies this far behind the target
const axe_hang: u8 = 3;
const axe_width: i64 = 1200;

fn axeActive(id: u32) bool {
    for (axes[0..axe_count]) |a| {
        if (a.owner == id) return true;
    }
    return false;
}

fn throwAxe(u: *Unit, tx: i64, ty: i64) void {
    if (axe_count >= axes.len) return;
    var dx = tx - @as(i64, u.x);
    var dy = ty - @as(i64, u.y);
    var d: i64 = @intCast(isqrt(@intCast(dx * dx + dy * dy)));
    if (d == 0) {
        dx = 0;
        dy = if (u.team == 0) 1 else -1;
        d = 1;
    }
    axes[axe_count] = .{
        .owner = u.id,
        .team = u.team,
        .src = u.stats,
        .ox = u.x,
        .oy = u.y,
        .x = u.x,
        .y = u.y,
        .dx = @divTrunc(dx * 1024, d),
        .dy = @divTrunc(dy * 1024, d),
        .far = d + axe_over,
        .went = 0,
        .phase = 0,
        .wait = 0,
        .dmg = u.stats.damage,
        .hit_ids = undefined,
        .hit_n = 0,
        .hit_towers = 0,
        .smash = u.stats.evo == EVO_EXECUTIONER and d <= 4000,
    };
    axes[axe_count].dmg = if (axes[axe_count].smash) pct16(u.stats.damage, 135) else u.stats.damage;
    axe_count += 1;
}

fn axeHits(a: *Axe) void {
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team == a.team or o.state == .invulnerable or hidden(o)) continue;
        if (!canHit(a.src, o.stats)) continue;
        var seen = false;
        for (a.hit_ids[0..a.hit_n]) |id| {
            if (id == o.id) seen = true;
        }
        if (seen) continue;
        const dx = @as(i64, o.x) - a.x;
        const dy = @as(i64, o.y) - a.y;
        const r: i64 = axe_width + @as(i64, o.stats.size);
        if (dx * dx + dy * dy > r * r) continue;
        dealDamage(o, a.dmg);
        if (a.smash and a.phase == 0) knockAlong(o, a.dx, a.dy, 1024, 1600);
        if (a.hit_n < a.hit_ids.len) {
            a.hit_ids[a.hit_n] = o.id;
            a.hit_n += 1;
        }
    }
    for (&towers, 0..) |*t, ti| {
        if (t.hp == 0 or t.team == a.team) continue;
        const bit: u8 = @as(u8, 1) << @as(u3, @intCast(ti));
        if (a.hit_towers & bit != 0) continue;
        if (distSqToTower(@intCast(a.x), @intCast(a.y), t) > axe_width * axe_width) continue;
        t.hp -|= @as(u32, a.dmg);
        a.hit_towers |= bit;
    }
}

fn stepAxes() void {
    var i: usize = 0;
    while (i < axe_count) {
        const a = &axes[i];
        var done = false;
        if (a.phase == 0) {
            a.went += axe_speed;
            if (a.went >= a.far) a.went = a.far;
            a.x = a.ox + @divTrunc(a.dx * a.went, 1024);
            a.y = a.oy + @divTrunc(a.dy * a.went, 1024);
            axeHits(a);
            if (a.went >= a.far) {
                a.phase = 1;
                a.wait = axe_hang;
                a.hit_n = 0;
                a.hit_towers = 0;
            }
        } else if (a.phase == 1) {
            if (a.wait > 0) {
                a.wait -= 1;
            } else {
                a.phase = 2;
            }
        } else {
            var owner: ?*Unit = null;
            for (units[0..unit_count]) |*o| {
                if (o.id == a.owner and o.hp != 0) owner = o;
            }
            if (owner) |o| {
                const dx = @as(i64, o.x) - a.x;
                const dy = @as(i64, o.y) - a.y;
                const d: i64 = @intCast(isqrt(@intCast(dx * dx + dy * dy)));
                if (d <= axe_back_speed) {
                    a.x = o.x;
                    a.y = o.y;
                    done = true;
                } else {
                    a.x += @divTrunc(dx * axe_back_speed, d);
                    a.y += @divTrunc(dy * axe_back_speed, d);
                }
                axeHits(a);
            } else {
                done = true;
            }
        }
        if (done) {
            axe_count -= 1;
            axes[i] = axes[axe_count];
        } else {
            i += 1;
        }
    }
}

// ---------------------------------------------------------------- update 9 mechanics

// a melee blow: no shot, short reach (parry and reflect work on these only)
fn isMelee(s: *const UnitStats) bool {
    return s.projectile == 0 and s.range <= 2560 and s.is_spell == 0;
}

// curse: marks a troop that does not spawn anything when it dies
fn applyCurse(o: *Unit, secs: u8, team: u8) void {
    if (secs == 0 or o.stats.is_building == 1 or o.stats.death_spawn != null) return;
    o.curse_ticks = @as(u16, secs) * 20;
    o.curse_team = team;
    o.curse_goblin = false;
}

// shotgun: how many of the pellets reach a target `d` away
fn pelletDmg(u: *const Unit, tx: i64, ty: i64, dmg: u16) u16 {
    const s = u.stats;
    if (s.pellets == 0) return dmg;
    const dx = tx - @as(i64, u.x);
    const dy = ty - @as(i64, u.y);
    const d: i64 = @intCast(isqrt(@intCast(dx * dx + dy * dy)));
    const full: i64 = s.pellet_full;
    var n: i64 = s.pellets;
    if (full > 0 and d > full) n = @max(1, @divTrunc(n * full, d));
    return @intCast(@min(65535, @as(i64, dmg) * n));
}

// ronin: the first melee blow after the cooldown is blocked and goes back double
fn parried(u: *Unit, o: *Unit) bool {
    if (o.stats.parry_ticks == 0 or o.parry_cd != 0 or !isMelee(u.stats)) return false;
    o.parry_cd = o.stats.parry_ticks;
    dealDamage(u, u.stats.damage *| 2);
    return true;
}

// electro dragon: after the first target the blow jumps to the nearest other enemy (within chain_range of the last one)
fn chainFrom(u: *Unit, first: *Unit, dmg: u16) void {
    var hit: [max_units]bool = @splat(false);
    for (units[0..unit_count], 0..) |*q, i| {
        if (q == first) hit[i] = true;
    }
    var cur: *Unit = first;
    const r: i64 = u.stats.chain_range;
    var n: u8 = 1;
    while (n < u.stats.chain_hits) : (n += 1) {
        var best: ?usize = null;
        var best_d2: i64 = std.math.maxInt(i64);
        for (units[0..unit_count], 0..) |*q, i| {
            if (hit[i] or q.hp == 0 or q.team == u.team or q.state == .invulnerable or hidden(q)) continue;
            if (!canHit(u.stats, q.stats)) continue;
            const dx = @as(i64, q.x) - @as(i64, cur.x);
            const dy = @as(i64, q.y) - @as(i64, cur.y);
            const d2 = dx * dx + dy * dy;
            if (d2 <= r * r and d2 < best_d2) {
                best = i;
                best_d2 = d2;
            }
        }
        const bi = best orelse break;
        hit[bi] = true;
        dealDamage(&units[bi], dmg);
        if (u.stats.stun > units[bi].stun_ticks) units[bi].stun_ticks = u.stats.stun;
        cur = &units[bi];
    }
}

// battle healer: friendly troops (not buildings) within `radius` get `amount` hp back, up to their maximum
fn healAround(u: *const Unit, amount: u16, radius: u16) void {
    const r: i64 = radius;
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team != u.team or o.stats.is_building == 1) continue;
        const dx = @as(i64, o.x) - @as(i64, u.x);
        const dy = @as(i64, o.y) - @as(i64, u.y);
        if (dx * dx + dy * dy <= r * r) o.hp = @min(o.stats.hp, o.hp +| amount);
    }
}

// rune giant: every 3rd blow of an enchanted troop hits for its bonus on top
fn enchantHit(u: *Unit, tu: ?*Unit, tt: ?*Tower) void {
    u.ench_cnt += 1;
    if (u.ench_cnt < 3) return;
    u.ench_cnt = 0;
    if (tu) |o| {
        dealDamage(o, u.ench_bonus);
    } else if (tt) |t| {
        t.hp -|= @as(u32, u.ench_bonus);
    }
}

// the giant keeps its two enchanted troops topped up (nearest friendly troops first) and renews the 5 s timer
fn runeEnchant(u: *Unit) void {
    var mine: u8 = 0;
    for (units[0..unit_count]) |*o| {
        if (o.hp != 0 and o.ench_src == u.id) {
            o.ench_left = 100;
            mine += 1;
        }
    }
    const r: i64 = u.stats.enchant_range;
    while (mine < u.stats.enchant_max) {
        var best: ?*Unit = null;
        var best_d2: i64 = std.math.maxInt(i64);
        for (units[0..unit_count]) |*o| {
            if (o == u or o.hp == 0 or o.team != u.team or o.stats.is_building == 1 or o.ench_src != 0) continue;
            if (o.stats.damage == 0 and o.stats.rider == null) continue;
            const dx = @as(i64, o.x) - @as(i64, u.x);
            const dy = @as(i64, o.y) - @as(i64, u.y);
            const d2 = dx * dx + dy * dy;
            if (d2 <= r * r and d2 < best_d2) {
                best = o;
                best_d2 = d2;
            }
        }
        const b = best orelse break;
        b.ench_src = u.id;
        b.ench_left = 100;
        b.ench_bonus = u.stats.enchant_bonus;
        b.ench_cnt = 0;
        mine += 1;
    }
}

fn enemyWithin(u: *const Unit, r: i64) bool {
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team == u.team or hidden(o) or o.state == .invulnerable) continue;
        const dx = @as(i64, o.x) - @as(i64, u.x);
        const dy = @as(i64, o.y) - @as(i64, u.y);
        if (dx * dx + dy * dy <= r * r) return true;
    }
    return false;
}

// a second weapon (backpack goblins, bola, rocket launcher) on its own timer: aims like a unit with the helper's stats
fn riderFire(u: *Unit) void {
    const rs = u.stats.rider orelse return;
    if (u.rider_cd > 0) {
        u.rider_cd -= 1;
        return;
    }
    var probe = Unit.init(rs, u.x, u.y, u.team);
    switch (pickTarget(&probe)) {
        .none => {},
        .unit => |o| {
            var k: u8 = 0;
            while (k < u.stats.rider_count) : (k += 1) _ = fireShot(u.x, u.y, u.team, rs, rs.damage, rs.projectile, o, null, u.id, null);
            u.rider_cd = rs.hit_ticks;
        },
        .tower => |t| {
            const td: u16 = if (rs.tower_damage > 0) rs.tower_damage else rs.damage;
            var k: u8 = 0;
            while (k < u.stats.rider_count) : (k += 1) _ = fireShot(u.x, u.y, u.team, rs, td, rs.projectile, null, t, u.id, null);
            u.rider_cd = rs.hit_ticks;
        },
    }
}

// fisherman: the nearest ground troop in hook range is dragged up to his reach (the push is spent like a knockback)
fn hookPull(u: *Unit) bool {
    var best: ?*Unit = null;
    var best_d2: i64 = std.math.maxInt(i64);
    const lo: i64 = u.stats.hook_min;
    const hi: i64 = u.stats.hook_max;
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team == u.team or o.stats.fly == 1 or o.stats.is_building == 1) continue;
        if (o.state == .invulnerable or hidden(o) or o.stats.weight > 2) continue;
        const dx = @as(i64, o.x) - @as(i64, u.x);
        const dy = @as(i64, o.y) - @as(i64, u.y);
        const d2 = dx * dx + dy * dy;
        if (d2 < lo * lo or d2 > hi * hi or d2 >= best_d2) continue;
        best = o;
        best_d2 = d2;
    }
    const o = best orelse return false;
    const dx = @as(i64, o.x) - @as(i64, u.x);
    const dy = @as(i64, o.y) - @as(i64, u.y);
    const d: i64 = @intCast(isqrt(@intCast(best_d2)));
    if (d == 0) return false;
    const stay: i64 = @as(i64, u.stats.range) + @as(i64, o.stats.size);
    const pull = @divTrunc(@max(0, d - stay), 400) * 400;
    if (pull == 0) return false;
    o.kb_x = @intCast(@divTrunc(-dx * pull, d));
    o.kb_y = @intCast(@divTrunc(-dy * pull, d));
    o.state = .walk;
    o.has_tgt = false;
    o.lock_id = 0;
    return true;
}

fn attackTower(u: *Unit, t: *Tower) void {
    if (u.stats.champ == CH_PRINCE) u.rapid +|= 1;
    if (u.stats.boomerang == 1) {
        throwAxe(u, @as(i64, t.x), @as(i64, t.y));
        u.charge_dist = 0;
        return;
    }
    // ramping / charging attackers hit harder
    var dmg: u16 = u.stats.damage;
    if (u.stats.ramp_dmg2 > 0 and u.stats.ramp_stage_ticks > 0) {
        const stage = u.ramp_ticks / @as(u16, u.stats.ramp_stage_ticks);
        dmg = if (stage == 0) u.stats.damage else if (stage == 1) u.stats.ramp_dmg2 else u.stats.ramp_dmg3;
    } else if (u.stats.charge_range > 0 and u.charge_dist >= u.stats.charge_range) {
        dmg = u.stats.charge_damage;
    }
    dmg = pelletDmg(u, @as(i64, t.x), @as(i64, t.y), dmg);
    if (u.stats.evo == EVO_INFERNO and u.ramp_ticks >= 400) dmg = dmg *| 2;
    if (!(u.stats.projectile > 0 and fireShot(u.x, u.y, u.team, u.stats, dmg, u.stats.projectile, null, t, u.id, null))) {
        t.hp -|= @as(u32, dmg);
        if (u.stats.slow > t.slow) t.slow = u.stats.slow;
        if (u.stats.stun > t.stun) t.stun = u.stats.stun;
        if (u.stats.multi > 0) t.hp -|= @as(u32, dmg);
    }
    if (u.ench_src != 0) enchantHit(u, null, t);
    evoAttack(u, null, t);
    u.charge_dist = 0;
    if (u.stats.recoil > 0) recoilFrom(u, @as(i64, t.x), @as(i64, t.y));
    if (u.stats.die_on_hit == 1) u.hp = 0;
}

fn attackUnit(u: *Unit, o: *Unit) void {
    if (u.stats.champ == CH_PRINCE) u.rapid +|= 1;
    if (u.stats.boomerang == 1) {
        throwAxe(u, @as(i64, o.x), @as(i64, o.y));
        u.charge_dist = 0;
        return;
    }
    if (parried(u, o)) {
        u.charge_dist = 0;
        return;
    }
    if (evoSniper(u, o)) {
        u.charge_dist = 0;
        return;
    }
    var dmg: u16 = u.stats.damage;
    if (u.stats.ramp_dmg2 > 0 and u.stats.ramp_stage_ticks > 0) {
        const stage = u.ramp_ticks / @as(u16, u.stats.ramp_stage_ticks);
        dmg = if (stage == 0) u.stats.damage else if (stage == 1) u.stats.ramp_dmg2 else u.stats.ramp_dmg3;
    } else if (u.stats.charge_range > 0 and u.charge_dist >= u.stats.charge_range) {
        dmg = u.stats.charge_damage;
    }
    dmg = pelletDmg(u, @as(i64, o.x), @as(i64, o.y), dmg);
    if (u.stats.evo == EVO_INFERNO and u.ramp_ticks >= 400) dmg = dmg *| 2;
    dmg = evoPower(u, o, dmg);
    if (u.dmg_add_pct > 0) dmg = pct16(dmg, 100 + @as(u32, u.dmg_add_pct));
    // monk: every 3rd blow is the combo, more damage and a push
    var monk_combo = false;
    if (u.stats.champ == CH_MONK) {
        u.evo_n += 1;
        if (u.evo_n >= 3) {
            u.evo_n = 0;
            monk_combo = true;
            dmg = monk_combo_dmg;
        }
    }
    if (u.stats.hero == 9 and u.ab_left > 0) {
        // hero magic archer: the next shot after the dodge is a triple one
        dmg = pct16(dmg, 300);
        u.ab_left = 0;
    }
    if (u.stats.lifesteal > 0) u.hp = @intCast(@min(@as(u32, u.stats.hp) * 2, @as(u32, u.hp) + @as(u32, dmg) * u.stats.lifesteal / 100));
    if (!(u.stats.projectile > 0 and fireShot(u.x, u.y, u.team, u.stats, dmg, u.stats.projectile, o, null, u.id, null))) {
        if (u.stats.splash > 0) {
            areaEffect(@intCast(o.x), @intCast(o.y), u.team, .{ .r = u.stats.splash, .dmg = dmg, .slow = u.stats.slow }, u.stats);
        } else {
            if (u.stats.slow > o.slow_ticks) o.slow_ticks = u.stats.slow;
            dealDamage(o, dmg);
            if (u.stats.stun > o.stun_ticks) o.stun_ticks = u.stats.stun;
            applyCurse(o, u.stats.curse, u.team);
            if (u.stats.chain_hits > 1) chainFrom(u, o, dmg);
            if (u.stats.multi > 0) {
                // a second target in range takes the second hit, otherwise the first target takes both
                var second: ?*Unit = null;
                var second_d2: i64 = std.math.maxInt(i64);
                for (units[0..unit_count]) |*q| {
                    if (q == o or q == u or q.hp == 0 or q.team == u.team) continue;
                    if (q.state == .invulnerable or hidden(q) or !canHit(u.stats, q.stats)) continue;
                    const qx = @as(i64, u.x) - @as(i64, q.x);
                    const qy = @as(i64, u.y) - @as(i64, q.y);
                    const qd2 = qx * qx + qy * qy;
                    const qr: i64 = @as(i64, u.stats.range) + @as(i64, q.stats.size);
                    if (qd2 <= qr * qr and qd2 < second_d2) {
                        second = q;
                        second_d2 = qd2;
                    }
                }
                const second_hit = second orelse o;
                dealDamage(second_hit, dmg);
                if (u.stats.stun > second_hit.stun_ticks) second_hit.stun_ticks = u.stats.stun;
            }
        }
    }
    // electro giant: a melee attacker takes the reflected damage and is stunned
    if (o.stats.reflect_dmg > 0 and u.hp != 0 and isMelee(u.stats)) {
        dealDamage(u, o.stats.reflect_dmg);
        if (o.stats.reflect_stun > u.stun_ticks) u.stun_ticks = o.stats.reflect_stun;
    }
    if (u.ench_src != 0) enchantHit(u, o, null);
    if (monk_combo) knockAlong(o, @as(i64, o.x) - @as(i64, u.x), @as(i64, o.y) - @as(i64, u.y), vecLen(@as(i64, o.x) - @as(i64, u.x), @as(i64, o.y) - @as(i64, u.y)), 2000);
    evoAttack(u, o, null);
    u.charge_dist = 0;
    if (u.stats.recoil > 0) recoilFrom(u, @as(i64, o.x), @as(i64, o.y));
    if (u.stats.die_on_hit == 1) u.hp = 0;
}

// the shot `s` hit a guarding monk: it flies back from him to the one who fired it (a troop, or a tower, which takes a
// quarter of the damage). If the shooter is gone the shot just ends.
fn bounceShot(s: Shot, mk: *const Unit) void {
    var b = s;
    b.ox = mk.x;
    b.oy = mk.y;
    b.x = mk.x;
    b.y = mk.y;
    b.team = mk.team;
    b.bounced = true;
    b.from_id = mk.id;
    b.from_tower = null;
    b.unit_id = 0;
    b.tower = null;
    if (s.from_id != 0) {
        for (units[0..unit_count]) |*o| {
            if (o.id != s.from_id or o.hp == 0) continue;
            b.unit_id = o.id;
            b.tx = o.x;
            b.ty = o.y;
            break;
        }
        if (b.unit_id == 0) return;
    } else if (s.from_tower) |ft| {
        if (ft.hp == 0) return;
        b.tower = ft;
        b.tx = ft.x;
        b.ty = ft.y;
        b.dmg = pct16(s.dmg, 25);
    } else {
        return;
    }
    if (shot_count < shots.len) {
        shots[shot_count] = b;
        shot_count += 1;
    }
}

fn stepShots() void {
    var i: usize = 0;
    while (i < shot_count) {
        const sh = &shots[i];
        var reach: i64 = sh.speed;
        var target: ?*Unit = null;
        if (sh.unit_id != 0) {
            for (units[0..unit_count]) |*o| {
                if (o.id == sh.unit_id and o.hp != 0) {
                    target = o;
                    break;
                }
            }
            if (target) |o| {
                sh.tx = o.x;
                sh.ty = o.y;
                reach += o.stats.size;
            }
        }
        if (sh.tower) |t| reach += t.half;
        const dx = sh.tx - sh.x;
        const dy = sh.ty - sh.y;
        const d: i64 = @intCast(isqrt(@intCast(dx * dx + dy * dy)));
        if (d <= reach) {
            // a monk that is guarding sends a flying shot back to whoever fired it (once)
            if (target) |mk| {
                if (!sh.bounced and mk.stats.champ == CH_MONK and mk.ab_left > 0) {
                    bounceShot(sh.*, mk);
                    shot_count -= 1;
                    shots[i] = shots[shot_count];
                    continue;
                }
            }
            if (target) |o| {
                var plain = true;
                if (sh.src) |s| {
                    if (s.splash > 0) {
                        areaEffect(@intCast(o.x), @intCast(o.y), sh.team, .{ .r = s.splash, .dmg = sh.dmg, .slow = s.slow }, s);
                        plain = false;
                    } else if (s.slow > o.slow_ticks) {
                        o.slow_ticks = s.slow;
                    }
                }
                if (plain) dealDamage(o, sh.dmg);
                if (sh.src) |s| {
                    if (plain and s.stun > o.stun_ticks) o.stun_ticks = s.stun;
                    applyCurse(o, s.curse, sh.team);
                    if (s.knockback > 0) {
                        const kx = sh.tx - sh.ox;
                        const ky = sh.ty - sh.oy;
                        const kl: i64 = @intCast(isqrt(@intCast(kx * kx + ky * ky)));
                        knockAlong(o, kx, ky, kl, s.knockback);
                    }
                }
            } else if (sh.tower) |t| {
                if (t.hp != 0) {
                    t.hp -|= sh.dmg;
                    if (sh.src) |s| {
                        if (s.slow > t.slow) t.slow = s.slow;
                    }
                }
            } else if (sh.src) |s| {
                if (s.splash > 0) areaEffect(sh.tx, sh.ty, sh.team, .{ .r = s.splash, .dmg = sh.dmg, .slow = s.slow }, s);
            }
            if (sh.src) |s| {
                if (s.shrapnel_range > 0) shrapnel(sh, s, target);
            }
            shot_count -= 1;
            shots[i] = shots[shot_count];
        } else {
            sh.x += @divTrunc(dx * sh.speed, d);
            sh.y += @divTrunc(dy * sh.speed, d);
            i += 1;
        }
    }
}

const look_steps: usize = 6;

// ---------------------------------------------------------------- new mechanics

// every hit on a unit goes through here: invulnerable units take nothing,
// the shield absorbs damage first and the excess is lost (never reaches hp)
fn dealDamage(o: *Unit, dmg_in: u16) void {
    if (o.state == .invulnerable) return;
    var dmg = dmg_in;
    // evolved knight: takes much less while it is not hitting
    if (o.stats.idle_cut > 0 and o.cool == 0 and o.state != .attack) dmg = pct16(dmg, 100 - @as(u32, o.stats.idle_cut));
    // champions: the golden knight cannot be hurt while he dashes, the guarding monk takes 35%
    if ((o.stats.champ == CH_GOLD or o.stats.champ == CH_MINER) and o.ab_left > 0) return;
    if (o.stats.champ == CH_MONK and o.ab_left > 0) dmg = pct16(dmg, 35);
    // hero berserker: cannot drop below 1 hp while the ability lasts
    if (o.stats.hero == 14 and o.ab_left > 0 and o.shield == 0) {
        o.hp = @max(@as(u16, 1), o.hp -| dmg);
        return;
    }
    if (o.shield > 0) {
        if (o.stats.evo == EVO_WIZARD and dmg >= o.shield) {
            o.shield = 0;
            evoFirewall(o);
            return;
        }
        o.shield -|= dmg;
        return;
    }
    o.hp -|= dmg;
}

// a placed card spawns straight away (net.zig delays the placement itself): `deploy` ticks of rest, then it acts
fn spawnGroup(stats: *const UnitStats, count: u8, wx: u32, wy: u32, team: u8, deploy: u8, dy: i64) void {
    const probe = Unit.init(stats, wx, wy, team);
    var i: u8 = 0;
    while (i < count and unit_count < units.len) : (i += 1) {
        // a group sits on a grid around the point (4 units: 2 x 2, otherwise 4 per row)
        var ox: i64 = 0;
        var oy: i64 = 0;
        if ((stats == &three_musketeers or stats == &skeletons) and count == 3) {
            // a triangle around the cell: one in front (towards the enemy), two behind
            const f: i64 = if (team == 0) 1 else -1;
            ox = if (i == 0) 0 else if (i == 1) -780 else 780;
            oy = if (i == 0) f * 900 else -f * 450;
        } else if (stats.spawn_line == 1 and count > 1) {
            // royal recruits: one row across the lane, 1.5 tiles apart
            ox = (@as(i64, i) * 2 - (@as(i64, count) - 1)) * 750;
        } else if (count != 1) {
            const cols: i64 = if (count == 4) 2 else 4;
            const sp: i64 = if (count == 4) 700 else 600;
            const rows = @divTrunc(@as(i64, count) + cols - 1, cols);
            ox = @mod(@as(i64, i), cols) * sp - @divTrunc((cols - 1) * sp, 2);
            oy = @divTrunc(@as(i64, i), cols) * sp - @divTrunc((rows - 1) * sp, 2);
        }
        var ux: i64 = @as(i64, wx) + ox;
        var uy: i64 = @as(i64, wy) + oy + dy;
        if (!walkable(&probe, ux, uy)) {
            ux = wx;
            uy = wy;
        }
        units[unit_count] = Unit.init(stats, @intCast(ux), @intCast(uy), team);
        units[unit_count].deploy = deploy +| stats.stagger * i;
        units[unit_count].id = next_id;
        next_id += 1;
        unit_count += 1;
    }
}

// the 16 directions of a ring, every 22.5 degrees, x / y times 1000 (whole numbers only: the simulation must be
// the same on every phone)
const ring_dirs = [16][2]i64{
    .{ 1000, 0 },    .{ 924, 383 },   .{ 707, 707 },   .{ 383, 924 },
    .{ 0, 1000 },    .{ -383, 924 },  .{ -707, 707 },  .{ -924, 383 },
    .{ -1000, 0 },   .{ -924, -383 }, .{ -707, -707 }, .{ -383, -924 },
    .{ 0, -1000 },   .{ 383, -924 },  .{ 707, -707 },  .{ 924, -383 },
};

// what a spawner (witch, night witch) brings out stands on a ring around her, just clear of her body: the
// units do not overlap her, so they do not shove her, and they are all round her instead of on one side
fn spawnRing(stats: *const UnitStats, count: u8, wx: u32, wy: u32, host_size: u16, team: u8, deploy: u8) void {
    if (count == 0) return;
    const probe = Unit.init(stats, wx, wy, team);
    const radius: i64 = @as(i64, host_size) + @as(i64, stats.size) + 60;
    const n: usize = count;
    const phase: usize = if (n >= 3) 16 / (2 * n) else 0;
    var i: usize = 0;
    while (i < n and unit_count < units.len) : (i += 1) {
        const k: usize = (16 * i / n + phase) % 16;
        var ux: i64 = @as(i64, wx);
        var uy: i64 = @as(i64, wy);
        // a spot that is the river / a tower: try the opposite and the two side ones, else the middle
        for ([_]usize{ 0, 8, 4, 12 }) |turn| {
            const d = ring_dirs[(k + turn) % 16];
            const cx = @as(i64, wx) + @divTrunc(d[0] * radius, 1000);
            const cy = @as(i64, wy) + @divTrunc(d[1] * radius, 1000);
            if (walkable(&probe, cx, cy)) {
                ux = cx;
                uy = cy;
                break;
            }
        }
        units[unit_count] = Unit.init(stats, @intCast(ux), @intCast(uy), team);
        units[unit_count].deploy = deploy;
        units[unit_count].id = next_id;
        next_id += 1;
        unit_count += 1;
    }
}

// a bomb left on the ground that explodes when `left` runs out (balloon): the front-end draws it
pub const Blast = struct { x: i64, y: i64, team: u8, dmg: u16, r: i64, left: u8, total: u8, knock: i64 = 0, stun: u8 = 0, tdmg: u16 = 0 };
pub var blasts: [16]Blast = undefined;
pub var blast_count: usize = 0;

// rage zone left by a dead lumberjack (the wiki: radius 3 tiles, 5.5 s, +30% speed and attack speed for its
// team, friendly troops AND buildings): it also hurts the enemy once, when the bottle breaks. A unit that walks
// out of the zone keeps the rage for another second.
pub const rage_radius: i64 = 4800;
const rage_damage: u16 = 179;
const rage_tower_damage: u16 = 54;
const rage_linger: u8 = 20;
pub const Rage = struct { x: i64, y: i64, team: u8, left: u8, total: u8, r: i64 = rage_radius };
pub var rages: [8]Rage = undefined;
pub var rage_count: usize = 0;

fn inRage(x: i64, y: i64, team: u8) bool {
    for (rages[0..rage_count]) |z| {
        if (z.team != team) continue;
        const dx = x - z.x;
        const dy = y - z.y;
        if (dx * dx + dy * dy <= z.r * z.r) return true;
    }
    return false;
}

fn stepBlasts() void {
    var i: usize = 0;
    while (i < blast_count) {
        blasts[i].left -= 1;
        if (blasts[i].left == 0) {
            const b = blasts[i];
            areaEffect(b.x, b.y, b.team, .{ .r = b.r, .dmg = b.dmg, .knock = b.knock, .stun = b.stun }, null);
            for (&towers) |*t| {
                if (t.hp == 0 or t.team == b.team) continue;
                if (distSqToTower(@intCast(b.x), @intCast(b.y), t) <= b.r * b.r) {
                    t.hp -|= if (b.tdmg > 0) b.tdmg else b.dmg;
                    if (b.stun > t.stun) t.stun = b.stun;
                }
            }
            blast_count -= 1;
            blasts[i] = blasts[blast_count];
        } else {
            i += 1;
        }
    }
}

// the goblin `u` fell: if no hero goblin (and no banner) of its team is left on the arena, a banner is put where it stood
fn dropBanner(u: *const Unit) void {
    for (units[0..unit_count]) |*o| {
        if (o == u or o.hp == 0 or o.team != u.team) continue;
        if (o.stats.hero == HERO_GOBLINS) return; // a goblin is still alive, or the banner of the other one is standing
    }
    spawnGroup(&goblin_banner, 1, u.x, u.y, u.team, 1, 0);
}

// death damage and death spawns, once per dead unit
fn handleDeaths() void {
    var again = true;
    while (again) {
        again = false;
        var i: usize = 0;
        while (i < unit_count) : (i += 1) {
            const u = &units[i];
            if (u.hp != 0 or u.dead_done) continue;
            u.dead_done = true;
            again = true;
            const s = u.stats;
            if (s.is_building == 0 and s.champ != CH_KING) collectSoul();
            // a hero that dies while its ability is on its way gets the elixir back
            if (s.hero != 0 and u.ab_delay > 0) elixir[u.team] = @min(elixir_max, elixir[u.team] +| s.ab_cost);
            // hero goblins: the last one of them to fall drops the banner
            if (s.hero == HERO_GOBLINS and s != &goblin_banner) dropBanner(u);
            if (s.death_damage > 0 or s.death_slow > 0) {
                if (s.death_delay > 0 and blast_count < blasts.len) {
                    blasts[blast_count] = .{ .x = u.x, .y = u.y, .team = u.team, .dmg = s.death_damage, .r = s.death_radius, .left = s.death_delay, .total = s.death_delay };
                    blast_count += 1;
                } else {
                    areaEffect(u.x, u.y, u.team, .{ .r = s.death_radius, .dmg = s.death_damage, .slow = s.death_slow }, null);
                    const dr: i64 = s.death_radius;
                    for (&towers) |*t| {
                        if (t.hp == 0 or t.team == u.team) continue;
                        if (distSqToTower(u.x, u.y, t) > dr * dr) continue;
                        t.hp -|= s.death_damage;
                        if (s.death_slow > t.slow) t.slow = s.death_slow;
                    }
                }
            }
            if (s.death_spawn) |ds| spawnGroup(ds, s.death_spawn_count, u.x, u.y, u.team, 10, 0);
            // evolved witch: a skeleton of hers that falls heals her (9% of her hp, up to 124%)
            if (u.owner != 0 and s.evo != EVO_SHADOW) {
                for (units[0..unit_count]) |*w| {
                    if (w.id != u.owner) continue;
                    if (w.hp != 0 and w.stats.evo == EVO_WITCH) {
                        const cap: u32 = @as(u32, w.stats.hp) * 124 / 100;
                        w.hp = @intCast(@min(cap, @as(u32, w.hp) + @as(u32, w.stats.hp) * 9 / 100));
                    }
                    break;
                }
            }
            // evolved skeleton army: while general gerry lives a fallen skeleton leaves its shadow
            if (s.evo == EVO_GERRY and u.owner != 0 and unit_count < units.len) {
                var alive = false;
                for (units[0..unit_count]) |*g| {
                    if (g.id == u.owner and g.hp != 0) alive = true;
                }
                if (alive) {
                    spawnGroup(&skeleton_shadow, 1, u.x, u.y, u.team, 1, 0);
                    units[unit_count - 1].owner = u.owner;
                }
            }
            // evolved lumberjack: his ghost stands up where he fell
            if (s.evo == EVO_LUMBER) spawnGroup(&lumberjack_ghost, 1, u.x, u.y, u.team, 1, 0);
            // the opponent is paid in elixir for the elixir golem and its parts
            if (s.elixir_on_death > 0) elixir[1 - u.team] = @min(elixir_max, elixir[1 - u.team] +| s.elixir_on_death);
            // cursed by the mother witch: it comes back as a cursed hog of the team that cursed it
            if (u.curse_ticks > 0 and s.is_building == 0 and s.death_spawn == null) {
                // the goblin curse spell turns it into a goblin, the mother witch into a cursed hog
                if (u.curse_goblin) spawnGroup(&goblins, 1, u.x, u.y, u.curse_team, 10, 0) else spawnGroup(&cursed_hog, 1, u.x, u.y, u.curse_team, 10, 0);
            }
            if (s.death_rage > 0 and rage_count < rages.len) {
                rages[rage_count] = .{ .x = u.x, .y = u.y, .team = u.team, .left = s.death_rage, .total = s.death_rage };
                rage_count += 1;
                areaEffect(u.x, u.y, u.team, .{ .r = rage_radius, .dmg = rage_damage }, null);
                for (&towers) |*t| {
                    if (t.hp == 0 or t.team == u.team) continue;
                    if (distSqToTower(u.x, u.y, t) <= rage_radius * rage_radius) t.hp -|= rage_tower_damage;
                }
            }
        }
    }
}

const jump_ticks: u8 = 8; // spirits are in the air this long (it used to be 4 ticks)
const dash_ticks: u8 = 8; // bandit dash
const spirit_pre_ticks: u8 = 5; // spirit crouches this long before it jumps
const dash_pre_ticks: u8 = 6; // bandit stops this long before she dashes
// the mega knight is in the air this long (it used to be 4 ticks)
const leap_air_ticks: u8 = 10;

// spirit lands: area damage / chain / freeze / heal, then it is gone
fn explode(u: *Unit) void {
    const s = u.stats;
    const x: i64 = u.x;
    const y: i64 = u.y;
    if (s.chain > 0) {
        var hit: [max_units]bool = @splat(false);
        const r: i64 = s.splash;
        var n: u8 = 0;
        while (n < s.chain) : (n += 1) {
            var best: ?usize = null;
            var best_d2: i64 = std.math.maxInt(i64);
            for (units[0..unit_count], 0..) |*o, i| {
                if (hit[i] or o.hp == 0 or o.team == u.team or o.state == .invulnerable) continue;
                if (!canHit(s, o.stats)) continue;
                const dx = @as(i64, o.x) - x;
                const dy = @as(i64, o.y) - y;
                const d2 = dx * dx + dy * dy;
                if (d2 <= r * r and d2 < best_d2) {
                    best = i;
                    best_d2 = d2;
                }
            }
            const bi = best orelse break;
            hit[bi] = true;
            dealDamage(&units[bi], s.damage);
            if (s.stun > units[bi].stun_ticks) units[bi].stun_ticks = s.stun;
        }
    } else if (s.damage > 0) {
        areaEffect(x, y, u.team, .{ .r = s.splash, .dmg = s.damage, .stun = s.stun, .slow = s.slow }, s);
    }
    if (s.damage > 0) {
        const tr: i64 = if (s.chain > 0) 1600 else s.splash;
        for (&towers) |*t| {
            if (t.hp == 0 or t.team == u.team) continue;
            if (distSqToTower(u.x, u.y, t) > tr * tr) continue;
            t.hp -|= s.damage;
            if (s.stun > t.stun) t.stun = s.stun;
            if (s.slow > t.slow) t.slow = s.slow;
        }
    }
    if (s.evo == EVO_ICE_SPIRIT) {
        // frost blast: the same freeze and damage once more 3 s later
        const fr: i64 = s.splash;
        for (units[0..unit_count]) |*o| {
            if (o.hp == 0 or o.team == u.team or o.state == .invulnerable) continue;
            if (!canHit(s, o.stats)) continue;
            const fdx = @as(i64, o.x) - x;
            const fdy = @as(i64, o.y) - y;
            if (fdx * fdx + fdy * fdy <= fr * fr) {
                o.refreeze = 60;
                o.refreeze_dmg = s.damage;
            }
        }
    }
    if (s.heal > 0) {
        const hr: i64 = s.heal_radius;
        for (units[0..unit_count]) |*o| {
            if (o == u or o.hp == 0 or o.team != u.team) continue;
            const dx = @as(i64, o.x) - x;
            const dy = @as(i64, o.y) - y;
            if (dx * dx + dy * dy <= hr * hr) o.hp = @min(o.stats.hp, o.hp +| s.heal);
        }
    }
    u.hp = 0;
}

// firecracker: the rocket keeps going behind the target and hits everything on the line
fn shrapnel(sh: *const Shot, s: *const UnitStats, primary: ?*Unit) void {
    const dx = sh.tx - sh.ox;
    const dy = sh.ty - sh.oy;
    const len: i64 = @intCast(isqrt(@intCast(dx * dx + dy * dy)));
    if (len == 0) return;
    const range: i64 = s.shrapnel_range;
    const width: i64 = s.shrapnel_width;
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team == sh.team or o.state == .invulnerable) continue;
        if (primary) |p| {
            if (p == o) continue;
        }
        if (!canHit(s, o.stats)) continue;
        const rx = @as(i64, o.x) - sh.ox;
        const ry = @as(i64, o.y) - sh.oy;
        const along = @divTrunc(rx * dx + ry * dy, len);
        const cv = rx * dy - ry * dx;
        const cross = @divTrunc(if (cv < 0) -cv else cv, len);
        const sz: i64 = o.stats.size;
        // a rolling boulder (knockback) hits everything on its whole line, a rocket only what is behind the target
        const from: i64 = if (s.knockback > 0) -sz else len - sz;
        if (along >= from and along <= range and cross <= width + sz) {
            dealDamage(o, sh.dmg);
            if (s.knockback > 0) knockAlong(o, dx, dy, len, s.knockback);
        }
    }
    for (&towers) |*t| {
        if (t.hp == 0 or t.team == sh.team) continue;
        if (sh.tower) |pt| {
            if (pt == t) continue;
        }
        const rx = @as(i64, t.x) - sh.ox;
        const ry = @as(i64, t.y) - sh.oy;
        const along = @divTrunc(rx * dx + ry * dy, len);
        const cv = rx * dy - ry * dx;
        const cross = @divTrunc(if (cv < 0) -cv else cv, len);
        if (along >= len - t.half and along <= range and cross <= width + t.half) t.hp -|= sh.dmg;
    }
}

fn walkable(u: *const Unit, x: i64, y: i64) bool {
    if (x < 0 or y < 0) return false;
    const col_i = @divTrunc(x, units_tile);
    const row_i = @divTrunc(y, units_tile);
    if (col_i >= 18 or row_i >= 32) return false;
    if (u.stats.fly == 1) return true;
    const col: usize = @intCast(col_i);
    const row: usize = 31 - @as(usize, @intCast(row_i));
    const t = tower_at[row][col];
    if (t >= 0) return !bitSet(alive_mask, @intCast(t));
    return switch (field[row][col]) {
        .empty, .bridge => true,
        .river => u.stats.can_jump == 1,
        .nothing, .tower => false,
    };
}

fn nudge(u: *Unit, dx: i64, dy: i64) void {
    const nx = @as(i64, u.x) + dx;
    if (walkable(u, nx, @as(i64, u.y))) u.x = @intCast(nx);
    const ny = @as(i64, u.y) + dy;
    if (walkable(u, @as(i64, u.x), ny)) u.y = @intCast(ny);
}

// a miner that is still digging is not on the field: it neither pushes nor is pushed
fn isDigging(u: *const Unit) bool {
    return u.stats.dig_ticks > 0 and u.deploy > 0;
}

// how hard a body of this weight resists being shoved (weight 0 light ... 4 golem). The overlap of two bodies is
// shared out by these masses: the one that gives way takes  other / (sum)  of it. So only a really heavy body
// (3, 4) shoves a light one away almost completely (16 : 1 -> 94% / 6%), a medium one (2) only 80% / 20%,
// and the lighter of two ordinary bodies (1 against 2) still gives way, but only two thirds of the overlap.
fn pushMass(w: u8) i64 {
    const table = [_]i64{ 1, 2, 5, 16, 24 };
    return table[@min(w, table.len - 1)];
}

// Overlapping bodies of the same layer (ground / air) are pushed apart along the line between the centres by
// exactly the overlap, shared out by pushMass: bodies of equal weight give way half and half, so they just go
// around one another. Air and ground never push each other; buildings are handled by pushFromSolids.
fn separate() void {
    for (0..unit_count) |i| {
        for (i + 1..unit_count) |j| {
            const a = &units[i];
            const b = &units[j];
            if (a.hp == 0 or b.hp == 0) continue;
            if (a.stats.fly != b.stats.fly) continue;
            if (a.stats.is_building == 1 or b.stats.is_building == 1) continue;
            if (isDigging(a) or isDigging(b)) continue;
            const ma = pushMass(a.stats.weight);
            const mb = pushMass(b.stats.weight);
            const min_d: i64 = @as(i64, a.stats.size) + @as(i64, b.stats.size);
            const dx = @as(i64, b.x) - @as(i64, a.x);
            const dy = @as(i64, b.y) - @as(i64, a.y);
            const d2 = dx * dx + dy * dy;
            if (d2 >= min_d * min_d) continue;
            var px: i64 = 0;
            var py: i64 = 0;
            const dist: i64 = @intCast(isqrt(@intCast(d2)));
            if (dist == 0) {
                // exactly on top of each other: sideways, towards each one's own left / right by id
                px = if (a.id < b.id) min_d else -min_d;
            } else {
                px = @divTrunc(dx * (min_d - dist), dist);
                py = @divTrunc(dy * (min_d - dist), dist);
            }
            // a gives way by mb / (ma + mb) of the overlap, b by the rest
            const ax = @divTrunc(px * mb, ma + mb);
            const ay = @divTrunc(py * mb, ma + mb);
            nudge(a, -ax, -ay);
            nudge(b, px - ax, py - ay);
        }
    }
}

// one way of mirroring a ground unit into the frame of the path tables, with the way's length (maxInt = no way)
const Frame = struct { flip_h: bool, mask: u8, cy: usize, cx: usize, table: *const Dist, lo: usize, hi: usize, cost: u16 };

fn frameFor(u: *const Unit, col: usize, row: usize, flip_h: bool) Frame {
    const flip_v = u.team == 1;
    var mask = alive_mask;
    if (flip_v) mask = ((mask >> 2) & 1) | (((mask >> 3) & 1) << 1) | ((mask & 1) << 2) | (((mask >> 1) & 1) << 3) | (((mask >> 5) & 1) << 4) | (((mask >> 4) & 1) << 5);
    if (flip_h) mask = ((mask >> 1) & 1) | ((mask & 1) << 1) | (((mask >> 3) & 1) << 2) | (((mask >> 2) & 1) << 3) | (((mask >> 4) & 1) << 4) | (((mask >> 5) & 1) << 5);
    const cy = if (flip_v) 31 - row else row;
    const cx = if (flip_h) 17 - col else col;
    const on_lane = cx >= 2 and cx < 5;
    const river_near = cy >= 13 and cy <= 18;
    const jump = (u.stats.can_jump == 1 or u.stats.fly == 1) and river_near and !on_lane;
    // bit 0 = the princess tower of the unit's own side, bit 5 = the king (in the mirrored frame)
    const v: usize = if (bitSet(mask, 0) or bitSet(mask, 5)) 1 else 0;
    const table: *const Dist = if (jump) &tables_jump[v][mask] else &tables_lane[v][mask];
    return .{
        .flip_h = flip_h,
        .mask = mask,
        .cy = cy,
        .cx = cx,
        .table = table,
        .lo = if (jump) 0 else 2,
        .hi = if (jump) 18 else 5,
        .cost = table[cy][cx],
    };
}

// A body that cannot shove the one in front of it (that one is at least as heavy) goes AROUND it instead of leaning
// on it for ever (a valkyrie behind her own mega knight, a hog behind an enemy giant). Returns the point to head for.
// The unit it is after (lock_id) is never a blocker, and bodies it can shove are not either.
fn aroundBlockers(u: *const Unit, gx: u32, gy: u32) [2]u32 {
    const dx = @as(i64, gx) - @as(i64, u.x);
    const dy = @as(i64, gy) - @as(i64, u.y);
    const d: i64 = @intCast(isqrt(@intCast(dx * dx + dy * dy)));
    if (d < 200) return .{ gx, gy };
    const my_mass = pushMass(u.stats.weight);
    var found = false;
    var best_along: i64 = std.math.maxInt(i64);
    var best_side: i64 = 0;
    for (units[0..unit_count]) |*o| {
        if (o == u or o.hp == 0 or o.id == u.lock_id) continue;
        if (o.stats.fly != u.stats.fly or o.stats.is_building == 1 or isDigging(o)) continue;
        if (pushMass(o.stats.weight) < my_mass) continue;
        const rx = @as(i64, o.x) - @as(i64, u.x);
        const ry = @as(i64, o.y) - @as(i64, u.y);
        const along = @divTrunc(rx * dx + ry * dy, d);
        if (along <= 0 or along > 3200) continue;
        const side = @divTrunc(-rx * dy + ry * dx, d); // + : the body is on the left of the way
        const clear: i64 = @as(i64, u.stats.size) + @as(i64, o.stats.size) + 300;
        const lat = if (side < 0) -side else side;
        if (lat >= clear) continue;
        if (along < best_along) {
            found = true;
            best_along = along;
            best_side = side;
        }
    }
    if (!found) return .{ gx, gy };
    // go to the side the body is NOT on (dead ahead: by id, so two units do not both dodge the same way)
    const sgn: i64 = if (best_side > 150) -1 else if (best_side < -150) 1 else if (u.id % 2 == 0) 1 else -1;
    const nx = @as(i64, u.x) + @divTrunc(dx * 1600, d) + @divTrunc(-dy * 1600 * sgn, d);
    const ny = @as(i64, u.y) + @divTrunc(dy * 1600, d) + @divTrunc(dx * 1600 * sgn, d);
    return .{ @intCast(std.math.clamp(nx, 0, 18 * units_tile - 1)), @intCast(std.math.clamp(ny, 0, 32 * units_tile - 1)) };
}

// ---------------------------------------------------------------- chasing across the river
// The river is the two rows y = 15, 16 (world y 24000 .. 27200); a ground walker that sees an enemy on the other
// bank must not walk at it in a straight line (that is the water: it used to step to the bank, get its step
// refused and fall back to the lane path, and the two kept taking turns - the unit seemed to speed up and slow
// down). It goes to the nearer bridge, over it, and only then straight at the target.
const river_lo: i64 = 24000;
const river_hi: i64 = 27200;
const bridge_xs = [2]i64{ 5600, 23200 };
const bridge_reach: i64 = 1600; // how far off the bridge's axis it may still step straight onto it

// 0 = below the river, 1 = above it, -1 = in the river / on a bridge
fn riverSide(y: i64) i8 {
    if (y < river_lo) return 0;
    if (y >= river_hi) return 1;
    return -1;
}

fn absI(v: i64) i64 {
    return if (v < 0) -v else v;
}

// the point to walk to instead of the target itself, or null: go straight (same bank, or a target in the water)
fn bridgeGoal(u: *const Unit, tx: u32, ty: u32) ?[2]u32 {
    if (u.stats.fly == 1 or u.stats.can_jump == 1) return null;
    const us = riverSide(u.y);
    const ts = riverSide(ty);
    if (ts < 0 or us == ts) return null;
    const ux: i64 = u.x;
    const target_x: i64 = tx;
    var bx: i64 = bridge_xs[0];
    if (us < 0) {
        // already on a bridge: the one it is on
        if (absI(ux - bridge_xs[1]) < absI(ux - bridge_xs[0])) bx = bridge_xs[1];
    } else {
        const c0 = absI(ux - bridge_xs[0]) + absI(target_x - bridge_xs[0]);
        const c1 = absI(ux - bridge_xs[1]) + absI(target_x - bridge_xs[1]);
        if (c1 < c0) bx = bridge_xs[1];
    }
    const exit_y: i64 = if (ts == 0) river_lo - 800 else river_hi + 800;
    if (us < 0 or absI(ux - bx) <= bridge_reach) return .{ @intCast(bx), @intCast(exit_y) };
    const entry_y: i64 = if (us == 0) river_lo - 800 else river_hi + 800;
    return .{ @intCast(bx), @intCast(entry_y) };
}

// ---------------------------------------------------------------- update 12: evolution mechanics
// (wiki, level 11). The unit's `evo` says which one it is, evo_a / evo_n are its counters.
const ground_filter = UnitStats{ .cost = 0 };

fn vecLen(dx: i64, dy: i64) i64 {
    const l: i64 = @intCast(isqrt(@intCast(dx * dx + dy * dy)));
    return if (l == 0) 1 else l;
}

// one bomb: area damage on troops, a smaller one on towers
fn bombAt(team: u8, x: i64, y: i64, r: i64, dmg: u16, tdmg: u16, knock: i64) void {
    if (x < 0 or y < 0) return;
    areaEffect(x, y, team, .{ .r = r, .dmg = dmg, .knock = knock }, null);
    for (&towers) |*t| {
        if (t.hp == 0 or t.team == team) continue;
        if (distSqToTower(@intCast(x), @intCast(y), t) <= r * r) t.hp -|= @as(u32, tdmg);
    }
}

// archers: +25% on a troop 4.5 - 6 tiles away
fn evoPower(u: *const Unit, o: *const Unit, dmg: u16) u16 {
    if (u.stats.evo != EVO_ARCHERS) return dmg;
    const dx = @as(i64, o.x) - @as(i64, u.x);
    const dy = @as(i64, o.y) - @as(i64, u.y);
    const d2 = dx * dx + dy * dy;
    if (d2 >= 7200 * 7200 and d2 <= 9600 * 9600) return pct16(dmg, 125);
    return dmg;
}

// musketeer: 3 sniper shots, +80%, they go through everything on a strip 2 tiles each side of the target
// and as far as the end of the arena (no towers)
fn evoSniper(u: *Unit, o: *Unit) bool {
    if (u.stats.evo != EVO_MUSKETEER or u.evo_n >= 3) return false;
    u.evo_n += 1;
    const dmg = pct16(u.stats.damage, 180);
    const cx: i64 = o.x;
    for (units[0..unit_count]) |*q| {
        if (q.hp == 0 or q.team == u.team or q.state == .invulnerable or hidden(q)) continue;
        const dx = @as(i64, q.x) - cx;
        if (dx > 3200 or dx < -3200) continue;
        if (u.team == 0) {
            if (q.y < u.y) continue;
        } else {
            if (q.y > u.y) continue;
        }
        dealDamage(q, dmg);
    }
    return true;
}

// the shield of the evolved wizard breaks: damage and a 3 tile push all around
fn evoFirewall(o: *Unit) void {
    areaEffect(@as(i64, o.x), @as(i64, o.y), o.team, .{ .r = 4800, .dmg = o.stats.damage, .knock = 4800 }, null);
}

// called after every blow of an evolved unit
fn evoAttack(u: *Unit, o: ?*Unit, t: ?*Tower) void {
    const e = u.stats.evo;
    if (e == 0) return;
    const ux: i64 = u.x;
    const uy: i64 = u.y;
    switch (e) {
        // blade rage: every blow gives 5 s of rage (+30% speed and hit speed), the timer restarts on every blow
        EVO_BARBARIANS => u.rage_left = 100,
        // butterfly: the one it has just killed heals it, over its full hp up to +66%
        EVO_PEKKA => {
            var killed: u32 = 0;
            if (o) |q| {
                if (q.hp == 0) killed = q.stats.hp;
            } else if (t) |tw| {
                if (tw.hp == 0) killed = 800;
            }
            if (killed > 0) {
                const cap: u32 = @as(u32, u.stats.hp) * 166 / 100;
                u.hp = @intCast(@min(cap, @as(u32, u.hp) + killed / 2));
            }
        },
        // bouncing boom: the bomb jumps on twice, 2.5 tiles apart
        EVO_BOMBER => {
            if (o) |q| {
                const dx = @as(i64, q.x) - ux;
                const dy = @as(i64, q.y) - uy;
                const l = vecLen(dx, dy);
                var k: i64 = 1;
                while (k <= 2) : (k += 1) {
                    areaEffect(@as(i64, q.x) + @divTrunc(dx * 4000 * k, l), @as(i64, q.y) + @divTrunc(dy * 4000 * k, l), u.team, .{ .r = u.stats.splash, .dmg = u.stats.damage }, u.stats);
                }
            }
        },
        // whirlwind: every blow pulls troops within 5.5 tiles in and hits them a little
        EVO_VALKYRIE => {
            for (units[0..unit_count]) |*q| {
                if (q.hp == 0 or q.team == u.team or q.stats.is_building == 1 or q.state == .invulnerable) continue;
                const dx = ux - @as(i64, q.x);
                const dy = uy - @as(i64, q.y);
                const d2 = dx * dx + dy * dy;
                if (d2 > 8800 * 8800 or d2 < 2400 * 2400) continue;
                const l = vecLen(dx, dy);
                knockAlong(q, dx, dy, l, @intCast(@min(l - 1600, 4800)));
                dealDamage(q, u.stats.damage / 6);
            }
        },
        // shockwave: 2.5 tiles around it, ground only, a little damage and 1 tile back
        EVO_ROYAL_GIANT => areaEffect(ux, uy, u.team, .{ .r = 4000, .dmg = u.stats.damage / 8, .knock = 1600 }, &ground_filter),
        // uppercut: the first and every second blow throws the target 4 tiles towards its own crown towers
        EVO_MEGA_KNIGHT => {
            if (o) |q| {
                if (u.evo_n == 0) {
                    u.evo_n = 1;
                    var bx: i64 = 0;
                    var by: i64 = 0;
                    var bd: i64 = std.math.maxInt(i64);
                    for (&towers) |*tw| {
                        if (tw.hp == 0 or tw.team == u.team) continue;
                        const dd = distSqToTower(q.x, q.y, tw);
                        if (dd < bd) {
                            bd = dd;
                            bx = tw.x;
                            by = tw.y;
                        }
                    }
                    if (bd != std.math.maxInt(i64)) {
                        const dx = bx - @as(i64, q.x);
                        const dy = by - @as(i64, q.y);
                        knockAlong(q, dx, dy, vecLen(dx, dy), 6400);
                    }
                } else {
                    u.evo_n = 0;
                }
            }
        },
        // skele-cloning: every blow makes one more skeleton, up to 8
        EVO_SKELETONS => {
            var n: u8 = 0;
            for (units[0..unit_count]) |*q| {
                if (q.hp != 0 and q.team == u.team and q.stats == u.stats) n += 1;
            }
            if (n < 8) spawnGroup(u.stats, 1, u.x +| 400, u.y, u.team, 5, 0);
        },
        // obnoxious darts: poison until the target dies, stage 2 after 4 darts, stage 3 after 7
        EVO_DART => {
            if (o) |q| {
                q.poison_hits +|= 1;
                q.poison_lvl = if (q.poison_hits >= 7) 3 else if (q.poison_hits >= 4) 2 else 1;
            }
        },
        // frostbite fire: the 1st, 3rd, 5th ... shot slows everything 3 tiles around the target for 5.5 s
        EVO_PRINCESS => {
            if (u.evo_n % 2 == 0) {
                if (o) |q| areaEffect(@as(i64, q.x), @as(i64, q.y), u.team, .{ .r = 4800, .dmg = 0, .slow = 110 }, u.stats);
            }
            u.evo_n +%= 1;
        },
        // enraged: every blow makes the trail of rage wider
        EVO_GIANT => u.evo_n +|= 1,
        // hauntourage: the first blow after he has been hidden calls two souldiers, who hit where they land
        EVO_GHOST => {
            if (u.evo_n == 0) {
                u.evo_n = 1;
                areaEffect(ux, uy, u.team, .{ .r = 2400, .dmg = 81 }, null);
                spawnGroup(&souldier, 2, u.x, u.y, u.team, 4, 0);
            }
        },
        // green siege: a goblin comes out with the shell
        EVO_MORTAR => {
            const px: u32 = if (o) |q| q.x else if (t) |tw| tw.x else u.x;
            const py: u32 = if (o) |q| q.y else if (t) |tw| tw.y else u.y;
            spawnGroup(&goblins, 1, px, py, u.team, 10, 0);
        },
        else => {},
    }
}

// every tick of an evolved unit; also poison and the second freeze that other units put on this one
fn evoTick(u: *Unit) void {
    if (u.refreeze > 0) {
        u.refreeze -= 1;
        if (u.refreeze == 0) {
            dealDamage(u, u.refreeze_dmg);
            if (u.stun_ticks < 22) u.stun_ticks = 22;
        }
    }
    if (u.poison_lvl > 0 and tick_no % 20 == 0) {
        const dps: u16 = switch (u.poison_lvl) {
            1 => 51,
            2 => 115,
            else => 307,
        };
        dealDamage(u, dps);
    }
    const e = u.stats.evo;
    if (e == 0 or u.deploy > 0) return;
    const ux: i64 = u.x;
    const uy: i64 = u.y;
    switch (e) {
        // elite spears: a ground troop 3.5 - 5 tiles away gets a spear, a rage trail stays on the way; a new spear after 5 s
        EVO_ELITE => {
            if (u.evo_a > 0) {
                u.evo_a -= 1;
            } else {
                var best: ?*Unit = null;
                var bd: i64 = std.math.maxInt(i64);
                for (units[0..unit_count]) |*o| {
                    if (o.hp == 0 or o.team == u.team or o.stats.fly == 1 or o.stats.is_building == 1) continue;
                    if (o.state == .invulnerable or hidden(o)) continue;
                    const dx = @as(i64, o.x) - ux;
                    const dy = @as(i64, o.y) - uy;
                    const d2 = dx * dx + dy * dy;
                    if (d2 < 5600 * 5600 or d2 > 8000 * 8000) continue;
                    if (d2 < bd) {
                        bd = d2;
                        best = o;
                    }
                }
                if (best) |o| {
                    dealDamage(o, u.stats.damage);
                    u.evo_a = 100;
                    var k: i64 = 1;
                    while (k <= 2 and rage_count < rages.len) : (k += 1) {
                        rages[rage_count] = .{ .x = ux + @divTrunc((@as(i64, o.x) - ux) * k, 3), .y = uy + @divTrunc((@as(i64, o.y) - uy) * k, 3), .team = u.team, .left = 60, .total = 60 };
                        rage_count += 1;
                    }
                }
            }
        },
        // pulsating voltage: every time it comes out of the ground
        EVO_TESLA => {
            if (u.state == .invisible) {
                u.evo_n = 1;
            } else if (u.evo_n == 1) {
                u.evo_n = 0;
                areaEffect(ux, uy, u.team, .{ .r = 9600, .dmg = u.stats.damage, .stun = 10 }, null);
            }
        },
        // tricky sack: from 50% hp a goblin every 2.2 s, 2.5 tiles behind
        EVO_GOBLIN_GIANT => {
            if (@as(u32, u.hp) * 2 <= @as(u32, u.stats.hp)) {
                if (u.evo_a > 0) {
                    u.evo_a -= 1;
                } else {
                    u.evo_a = 44;
                    const back: i64 = if (u.team == 0) -4000 else 4000;
                    const gy: i64 = @max(@as(i64, 1600), @min(@as(i64, 49600), uy + back));
                    spawnGroup(&goblins, 1, u.x, @intCast(gy), u.team, 8, 0);
                }
            }
        },
        // netting trap: the closest troop within 4 tiles can neither move nor attack for 3 s, every 5 s
        EVO_HUNTER => {
            if (u.evo_a > 0) {
                u.evo_a -= 1;
            } else {
                var best: ?*Unit = null;
                var bd: i64 = std.math.maxInt(i64);
                for (units[0..unit_count]) |*o| {
                    if (o.hp == 0 or o.team == u.team or o.stats.is_building == 1) continue;
                    if (o.state == .invulnerable or hidden(o)) continue;
                    const dx = @as(i64, o.x) - ux;
                    const dy = @as(i64, o.y) - uy;
                    const d2 = dx * dx + dy * dy;
                    if (d2 > 6400 * 6400 or d2 >= bd) continue;
                    bd = d2;
                    best = o;
                }
                if (best) |o| {
                    if (o.stun_ticks < 60) o.stun_ticks = 60;
                    u.evo_a = 100;
                }
            }
        },
        // double trouble: at 75% hp the first barrel drops
        EVO_SKEL_BARREL => {
            if (u.evo_n == 0 and @as(u32, u.hp) * 4 <= @as(u32, u.stats.hp) * 3) {
                u.evo_n = 1;
                areaEffect(ux, uy, u.team, .{ .r = u.stats.death_radius, .dmg = u.stats.death_damage }, null);
                if (u.stats.death_spawn) |ds| spawnGroup(ds, u.stats.death_spawn_count, u.x, u.y, u.team, 10, 0);
            }
        },
        // enraged: from 50% hp a trail of rage every 1.4 s (1.5 s long, 2 tiles wide, +0.5 for every blow, up to 3.5)
        EVO_GIANT => {
            if (@as(u32, u.hp) * 2 <= @as(u32, u.stats.hp)) {
                if (u.evo_a > 0) {
                    u.evo_a -= 1;
                } else {
                    u.evo_a = 29;
                    if (rage_count < rages.len) {
                        const rr: i64 = 3200 + 800 * @as(i64, @min(u.evo_n, 3));
                        rages[rage_count] = .{ .x = ux, .y = uy, .team = u.team, .left = 30, .total = 30, .r = rr };
                        rage_count += 1;
                    }
                }
            }
        },
        // hauntourage: hidden again, the next blow calls the souldiers again
        EVO_GHOST => {
            if (u.state == .invisible) u.evo_n = 0;
        },
        // whack-a-drill: at 66% and 33% hp it leaves a goblin, goes under and comes up 90 degrees round the nearest
        // enemy crown tower (or on the same spot if none is close)
        EVO_DRILL => {
            const hp100 = @as(u32, u.hp) * 100;
            const full: u32 = u.stats.hp;
            const stage: u8 = if (hp100 <= full * 33) 2 else if (hp100 <= full * 66) 1 else 0;
            if (stage > u.evo_n) {
                u.evo_n = stage;
                spawnGroup(&drill_goblin, 1, u.x, u.y, u.team, 10, 0);
                var best: ?*Tower = null;
                var bd: i64 = std.math.maxInt(i64);
                for (&towers) |*tw| {
                    if (tw.hp == 0 or tw.team == u.team) continue;
                    const dd = distSqToTower(u.x, u.y, tw);
                    if (dd < bd) {
                        bd = dd;
                        best = tw;
                    }
                }
                if (best) |tw| {
                    if (bd <= 9600 * 9600) {
                        const tx: i64 = tw.x;
                        const ty: i64 = tw.y;
                        const dx = ux - tx;
                        const dy = uy - ty;
                        const ax = tx + dy;
                        const ay = ty - dx;
                        const bx = tx - dy;
                        const by = ty + dx;
                        const mid: i64 = 14400;
                        const a_first = @abs(ax - mid) <= @abs(bx - mid);
                        const fx = if (a_first) ax else bx;
                        const fy = if (a_first) ay else by;
                        const sx = if (a_first) bx else ax;
                        const sy = if (a_first) by else ay;
                        // it is shoved along under the ground to the new place instead of appearing there
                        if (walkable(u, fx, fy)) {
                            shoveTo(u, fx, fy, 16);
                        } else if (walkable(u, sx, sy)) {
                            shoveTo(u, sx, sy, 16);
                        }
                    }
                }
                // under the ground for a moment: nothing can hit it (the digging state of the card)
                u.deploy = 20;
            }
        },
        // the shadows of general gerry's skeletons live as long as he does
        EVO_SHADOW => {
            var alive = false;
            for (units[0..unit_count]) |*g| {
                if (g.id == u.owner and g.hp != 0) alive = true;
            }
            if (!alive) u.hp = 0;
        },
        // the lumberjack's ghost fades after 5.5 s
        EVO_LJ_GHOST => {
            if (u.evo_n == 0) {
                u.evo_n = 1;
                u.evo_a = 110;
            }
            if (u.evo_a > 0) u.evo_a -= 1 else u.hp = 0;
        },
        // hot spawn: a fire spirit every 2.4 s while it is attacking
        EVO_FURNACE => {
            if (u.state == .attack and u.spawn_cd > 48) u.spawn_cd = 48;
        },
        else => {},
    }
}

// a unit that has just come out of its deploy wait
fn evoDeploy(u: *Unit) void {
    switch (u.stats.evo) {
        EVO_TESLA => areaEffect(@as(i64, u.x), @as(i64, u.y), u.team, .{ .r = 9600, .dmg = u.stats.damage, .stun = 10 }, null),
        // barrage carnage: 9 bombs, 4 behind it and 5 in front, 2 tiles wide each, damage and a 1 tile push
        EVO_CANNON => {
            const f: i64 = if (u.team == 0) 1 else -1;
            const bx = [_]i64{ -3200, 3200, -1600, 1600, 0, -3200, 3200, -1600, 1600 };
            const by = [_]i64{ -1600, -1600, -4800, -4800, 4000, 4000, 4000, 8000, 8000 };
            for (bx, 0..) |dx, i| {
                bombAt(u.team, @as(i64, u.x) + dx, @as(i64, u.y) + f * by[i], 3200, 304, 89, 1600);
            }
        },
        else => {},
    }
}

// ---------------------------------------------------------------- update 13: champion abilities

// cloaked (the queen's cape) or hiding (royal ghost, bush ...): nothing aims at it
fn hidden(o: *const Unit) bool {
    return o.state == .invisible or o.stats.shadow == 1 or ((o.stats.champ == CH_QUEEN or o.stats.champ == CH_BOSS) and o.ab_left > 0);
}

// ticks between two hits: the cloaked queen shoots three times as fast
fn hitTicks(u: *const Unit) u8 {
    if (u.stats.champ == CH_QUEEN and u.ab_left > 0) return queen_cloak_hit;
    if (u.stats.champ == CH_PRINCE) return if (u.rapid >= 6) 8 else if (u.rapid >= 3) 12 else 24;
    return u.stats.hit_ticks;
}

// one dash of the golden knight: to the nearest ground troop within 6 tiles that he has not hit yet
fn goldDash(u: *Unit) bool {
    var best: ?*Unit = null;
    var bd: i64 = 0;
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team == u.team or o.stats.fly == 1 or o.stats.is_building == 1 or o.state == .invulnerable or hidden(o)) continue;
        var seen = false;
        for (u.dash_hit[0..u.dash_n]) |id| {
            if (id == o.id) seen = true;
        }
        if (seen) continue;
        const dx = @as(i64, o.x) - @as(i64, u.x);
        const dy = @as(i64, o.y) - @as(i64, u.y);
        const d2 = dx * dx + dy * dy;
        if (d2 > gold_dash_range * gold_dash_range) continue;
        if (best == null or d2 < bd) {
            best = o;
            bd = d2;
        }
    }
    const o = best orelse return false;
    if (u.dash_n >= u.dash_hit.len) return false;
    u.dash_hit[u.dash_n] = o.id;
    u.dash_n += 1;
    // he lunges at it and stops against its body (a shove that ends before the next dash, not a jump onto it)
    const gdx = @as(i64, o.x) - @as(i64, u.x);
    const gdy = @as(i64, o.y) - @as(i64, u.y);
    const gd: i64 = @intCast(isqrt(@intCast(gdx * gdx + gdy * gdy)));
    const stay: i64 = @as(i64, u.stats.size) + @as(i64, o.stats.size);
    if (gd > stay) shoveTo(u, @as(i64, o.x) - @divTrunc(gdx * stay, gd), @as(i64, o.y) - @divTrunc(gdy * stay, gd), @as(i64, gold_dash_ticks) - 1);
    dealDamage(o, gold_dash_dmg);
    return true;
}

// the delay of a champion ability has run out
fn champStart(u: *Unit) void {
    switch (u.stats.champ) {
        CH_MONK => u.ab_left = monk_guard_ticks,
        CH_MINER => {
            if (blast_count < blasts.len) {
                blasts[blast_count] = .{ .x = u.x, .y = u.y, .team = u.team, .dmg = 334, .r = 3200, .left = 20, .total = 20, .knock = 2800 };
                blast_count += 1;
            }
            u.ab_left = miner_dig_ticks;
            // the blast of his own bomb throws him to the mirror place across the arena (a shove, not a jump)
            shoveTo(u, 28800 - @as(i64, u.x), @as(i64, u.y), @as(i64, miner_dig_ticks) - 2);
        },
        CH_BOSS => {
            u.ab_left = boss_hide_ticks;
            // the grenade throws her 6 tiles back towards her own side while she is hidden
            const back: i64 = if (u.team == 0) -9600 else 9600;
            const by = @max(@as(i64, 800), @min(@as(i64, 50400), @as(i64, u.y) + back));
            shoveTo(u, @as(i64, u.x), by, @as(i64, boss_hide_ticks) - 2);
        },
        CH_PRINCE => royalRescue(u),
        CH_GOBLINSTEIN => {
            u.ab_left = link_ticks;
            linkPulse(u);
        },
        else => {},
    }
}

// Royal Rescue: Guardienne charges 4 tiles ahead of the prince (a 2 tile wide lane): every ground troop and building in it
// takes the damage and is pushed on ahead of her, then she stays where the charge ended
fn royalRescue(u: *Unit) void {
    const f: i64 = if (u.team == 0) 1 else -1;
    const x0: i64 = u.x;
    const y0: i64 = u.y;
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team == u.team or o.stats.fly == 1 or o.state == .invulnerable or hidden(o)) continue;
        const sz: i64 = o.stats.size;
        const dx = @as(i64, o.x) - x0;
        const dy = (@as(i64, o.y) - y0) * f;
        if (dx > prince_dash_half + sz or dx < -(prince_dash_half + sz) or dy < -sz or dy > prince_dash_len + sz) continue;
        dealDamage(o, prince_dash_dmg);
        knockAlong(o, 0, f * 1000, 1000, prince_push);
    }
    // she stops at the end of the lane; if that is water or a wall, as far as she can get
    const probe = Unit.init(&guardienne, u.x, u.y, u.team);
    var len: i64 = prince_dash_len;
    var ey: i64 = y0 + f * len;
    while (len > 0 and !walkable(&probe, x0, ey)) {
        len -= 800;
        ey = y0 + f * len;
    }
    ey = @max(800, @min(50400, ey));
    spawnGroup(&guardienne, 1, u.x, @intCast(ey), u.team, 6, 0);
}

// distance squared from the point p to the segment a - b
fn segDistSq(px: i64, py: i64, ax: i64, ay: i64, bx: i64, by: i64) i64 {
    const abx = bx - ax;
    const aby = by - ay;
    const apx = px - ax;
    const apy = py - ay;
    const len2 = abx * abx + aby * aby;
    const dot = apx * abx + apy * aby;
    if (len2 == 0 or dot <= 0) return apx * apx + apy * apy;
    if (dot >= len2) {
        const ex = px - bx;
        const ey = py - by;
        return ex * ex + ey * ey;
    }
    const qx = ax + @divTrunc(abx * dot, len2);
    const qy = ay + @divTrunc(aby * dot, len2);
    const ex = px - qx;
    const ey = py - qy;
    return ex * ex + ey * ey;
}

// one shock of the lightning link: the doctor to the monster (or its antenna), everything within 2 tiles of that line
fn linkPulse(u: *Unit) void {
    if (!u.ant_ok) return;
    const ax: i64 = u.x;
    const ay: i64 = u.y;
    const bx: i64 = u.ant_x;
    const by: i64 = u.ant_y;
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team == u.team or o.state == .invulnerable or hidden(o)) continue;
        const r: i64 = link_reach + @as(i64, o.stats.size);
        if (segDistSq(@as(i64, o.x), @as(i64, o.y), ax, ay, bx, by) > r * r) continue;
        dealDamage(o, link_dmg);
    }
    for (&towers) |*t| {
        if (t.hp == 0 or t.team == u.team) continue;
        const r: i64 = link_reach + t.half;
        if (segDistSq(@as(i64, t.x), @as(i64, t.y), ax, ay, bx, by) > r * r) continue;
        t.hp -|= @as(u32, link_tower_dmg);
    }
}

// the end of the miner's / boss's hiding: the shove has carried them, they pick a new target
fn champJump(u: *Unit) void {
    switch (u.stats.champ) {
        CH_MINER, CH_BOSS => {},
        else => return,
    }
    u.lock_id = 0;
    u.ramp_ticks = 0;
    u.has_tgt = false;
}

fn champTick(u: *Unit) void {
    if (u.stats.champ == 0) return;
    if (u.ab_cool > 0) u.ab_cool -= 1;
    // goblinstein: remember where his monster is (a dead monster leaves its antenna there)
    if (u.stats.champ == CH_GOBLINSTEIN) {
        for (units[0..unit_count]) |*m| {
            if (m.hp == 0 or m.team != u.team or m.stats != &goblinstein_monster) continue;
            u.ant_x = m.x;
            u.ant_y = m.y;
            u.ant_ok = true;
            break;
        }
    }
    // monk: the guard starts when the activation delay runs out
    if (u.ab_delay > 0) {
        u.ab_delay -= 1;
        if (u.ab_delay == 0) champStart(u);
        return;
    }
    if (u.ab_left > 0) {
        // the end of the hiding of the miner and of the boss (they were shoved at its start)
        if (u.ab_left == 1) champJump(u);
        if (u.stats.champ == CH_GOLD and u.ab_left % gold_dash_ticks == 0 and !goldDash(u)) {
            u.ab_left = 0;
            return;
        }
        if (u.stats.champ == CH_GOBLINSTEIN and u.ab_left % link_pulse_ticks == 0 and u.ab_left != link_ticks) linkPulse(u);
        u.ab_left -= 1;
    }
}

// the hero ability a card carries: its own, or the one of the troop that comes out of it (barbarian barrel)
fn heroOf(st: *const UnitStats) u8 {
    if (st.hero != 0) return st.hero;
    if (st.companion) |c| return c.hero;
    return 0;
}

// does the card have an ability button (a champion, a hero)
pub fn hasButton(st: *const UnitStats) bool {
    return st.champ != 0 or heroOf(st) != 0;
}

// the troop of `kind` that `team` has on the arena (alive and landed) and that the button belongs to: the champion, the
// hero, the banner of the goblins. null if there is none. If there are several, the one played last.
pub fn abilityUnit(kind: Kind, team: u8) ?*Unit {
    const st = unit_defs[@backingInt(kind)].stats;
    const h = heroOf(st);
    if (st.champ == 0 and h == 0) return null;
    var best: ?*Unit = null;
    for (units[0..unit_count]) |*u| {
        if (u.hp == 0 or u.team != team or u.deploy > 0) continue;
        if (st.champ != 0) {
            if (u.stats.champ != st.champ) continue;
        } else {
            if (u.stats.hero != h) continue;
            // the goblins: the press belongs to the banner, not to the goblins themselves
            if ((h == HERO_GOBLINS) != (u.stats == &goblin_banner)) continue;
        }
        if (best == null or u.id > best.?.id) best = u;
    }
    return best;
}

// 0 = the button works, otherwise ticks it still has to wait; -1 = no such troop on the arena
pub fn abilityWait(kind: Kind, team: u8) i32 {
    const u = abilityUnit(kind, team) orelse return -1;
    // a hero and the goblinstein have one use, then the button is spent
    if (u.ab_used or u.ab_delay > 0) return 1;
    // the boss bandit may use it only at half hp or less
    if (u.stats.champ == CH_BOSS and @as(u32, u.hp) * 2 > @as(u32, u.stats.hp)) return 1;
    return u.ab_cool;
}

// the button landed (net.zig, 20 ticks after it was pressed). false = nothing happened (the troop is dead, the ability is
// cooling down or spent, or there is not enough elixir): both phones decide the same way
pub fn useAbility(kind: Kind, team: u8) bool {
    if (team > 1) return false;
    const u = abilityUnit(kind, team) orelse return false;
    const card = unit_defs[@backingInt(kind)].stats;
    if (abilityWait(kind, team) != 0 or u.ab_left > 0 or u.ab_delay > 0 or elixir[team] < card.ab_cost) return false;
    elixir[team] -= card.ab_cost;
    if (u.stats.champ == 0) {
        heroPress(u);
        return true;
    }
    const st = u.stats;
    u.ab_cool = st.ab_cooldown;
    switch (st.champ) {
        // cloaking cape: invisible, the next shot comes at once instead of waiting out the slow swing
        CH_QUEEN => {
            u.ab_left = queen_cloak_ticks;
            if (u.atk_cd > queen_cloak_hit) u.atk_cd = queen_cloak_hit;
            if (u.cool > queen_cloak_hit) u.cool = queen_cloak_hit;
            u.lock_id = 0;
        },
        // soul summoning: a skeleton for every soul, 6 at least
        CH_KING => {
            const n: u8 = @max(king_souls_min, @min(king_souls_max, u.souls));
            u.souls = 0;
            spawnGroup(&skeletons, n, u.x, u.y, u.team, 10, 0);
        },
        // dashing dash: ten dashes, one every 4 ticks
        CH_GOLD => {
            u.dash_n = 0;
            u.dash_hit = @splat(0);
            u.ab_left = 10 * gold_dash_ticks;
        },
        // the rest start after their delay
        CH_MONK => u.ab_delay = monk_delay_ticks,
        CH_MINER => u.ab_delay = miner_delay_ticks,
        CH_BOSS => u.ab_delay = boss_delay_ticks,
        CH_PRINCE => u.ab_delay = prince_delay_ticks,
        CH_GOBLINSTEIN => {
            u.ab_used = true; // one use only
            u.ab_delay = link_delay_ticks;
        },
        else => {},
    }
    return true;
}

// a troop died: every skeleton king on the arena (either side) takes its soul
fn collectSoul() void {
    for (units[0..unit_count]) |*k| {
        if (k.hp == 0 or k.stats.champ != CH_KING) continue;
        if (k.souls < king_souls_max) k.souls += 1;
    }
}

// ticks between the press of a hero's button and its effect (the wiki: 1 s for most of them, 2.5 s for the bowler)
fn heroDelay(h: u8) u8 {
    return switch (h) {
        1, 2, 3, 4, 5, 6 => 20,
        11 => 50,
        else => 0,
    };
}

// the button of a hero landed: the ability is spent at once, the effect comes after its delay
fn heroPress(u: *Unit) void {
    u.ab_used = true;
    const d = heroDelay(u.stats.hero);
    if (d == 0) heroFire(u) else u.ab_delay = d;
}

fn heroTick(u: *Unit) void {
    if (u.stats.hero == 0 or u.deploy > 0) return;
    if (u.ab_left > 0) u.ab_left -= 1;
    if (u.ab_delay > 0) {
        u.ab_delay -= 1;
        if (u.ab_delay == 0) heroFire(u);
    }
}

fn heroFire(u: *Unit) void {
    const h = u.stats.hero;
    const ux: i64 = u.x;
    const uy: i64 = u.y;
    switch (h) {
        HERO_GOBLINS => { // banner: two more goblins come out a little behind it, the banner is spent
            const back: i64 = if (u.team == 0) -1000 else 1000;
            spawnGroup(&goblins, 2, u.x, u.y, u.team, 5, back);
            u.hp = 0;
        },
        1 => { // knight: shield and taunt, 7.5 tiles
            u.shield = 700;
            u.ab_left = 100;
            for (units[0..unit_count]) |*o| {
                if (o.hp == 0 or o.team == u.team) continue;
                const dx = @as(i64, o.x) - ux;
                const dy = @as(i64, o.y) - uy;
                if (dx * dx + dy * dy <= 12000 * 12000) o.lock_id = u.id;
            }
        },
        2 => { // giant: throws the strongest enemy troop within 2 tiles across the arena
            var best: ?*Unit = null;
            for (units[0..unit_count]) |*o| {
                if (o.hp == 0 or o.team == u.team or o.stats.is_building == 1 or o.state == .invulnerable) continue;
                const dx = @as(i64, o.x) - ux;
                const dy = @as(i64, o.y) - uy;
                if (dx * dx + dy * dy > 3200 * 3200) continue;
                if (best == null or o.hp > best.?.hp) best = o;
            }
            if (best) |o| {
                // thrown across the arena: a shove through the air over half a second, not a jump
                const ny: i64 = 51200 - @as(i64, o.y);
                if (walkable(o, @as(i64, o.x), ny)) shoveTo(o, @as(i64, o.x), ny, 10);
                if (o.stats.fly == 0) dealDamage(o, 250);
                o.has_tgt = false;
                o.lock_id = 0;
            }
        },
        3 => u.dmg_add_pct = 70, // mini pekka: pancakes
        4 => { // musketeer: auto turret in front
            const f: i64 = if (u.team == 0) 1600 else -1600;
            const ty: i64 = @max(1600, @min(49600, uy + f));
            if (unit_count < units.len) spawnGroup(&hero_turret, 1, u.x, @intCast(ty), u.team, 3, 0);
        },
        5, 17 => areaEffect(ux, uy, u.team, .{ .r = 4800, .dmg = if (h == 5) 220 else 160, .slow = 60 }, null), // snowstorm
        6 => { // wizard: fire tornadoes
            u.dmg_add_pct = 50;
            areaEffect(ux, uy, u.team, .{ .r = 4800, .dmg = 200 }, null);
        },
        8 => { // mega minion: warps to the weakest enemy and hits it
            var best: ?*Unit = null;
            for (units[0..unit_count]) |*o| {
                if (o.hp == 0 or o.team == u.team or o.state == .invulnerable or hidden(o)) continue;
                if (best == null or o.hp < best.?.hp) best = o;
            }
            if (best) |o| {
                // it is flung at the target and stops against it (a shove over 4 ticks, not a warp)
                const mdx = @as(i64, o.x) - @as(i64, u.x);
                const mdy = @as(i64, o.y) - @as(i64, u.y);
                const md: i64 = @intCast(isqrt(@intCast(mdx * mdx + mdy * mdy)));
                const mstay: i64 = @as(i64, u.stats.size) + @as(i64, o.stats.size);
                if (md > mstay) shoveTo(u, @as(i64, o.x) - @divTrunc(mdx * mstay, md), @as(i64, o.y) - @divTrunc(mdy * mstay, md), 4);
                dealDamage(o, 320);
            }
        },
        9 => u.ab_left = 400, // magic archer: next shot is a triple
        10 => { // balloon: the skeletrooper lands on the nearest ground enemy
            var best: ?*Unit = null;
            var bd: i64 = 0;
            for (units[0..unit_count]) |*o| {
                if (o.hp == 0 or o.team == u.team or o.stats.fly == 1 or o.state == .invulnerable or hidden(o)) continue;
                const dx = @as(i64, o.x) - ux;
                const dy = @as(i64, o.y) - uy;
                const d = dx * dx + dy * dy;
                if (best == null or d < bd) {
                    best = o;
                    bd = d;
                }
            }
            if (best) |o| areaEffect(@intCast(o.x), @intCast(o.y), u.team, .{ .r = 1600, .dmg = 300 }, null);
        },
        11 => areaEffect(ux, uy, u.team, .{ .r = 6000, .dmg = 250, .knock = 2400 }, null), // bowler: boulders
        12 => u.dmg_add_pct = 60, // dark prince: dismounted
        13 => if (unit_count < units.len) spawnGroup(&tomb_queen, 1, u.x, u.y, u.team, 3, 0),
        14 => { // berserker: bear spirit
            u.ab_left = 120;
            u.dmg_add_pct = 50;
        },
        15 => { // valkyrie: whirlwind
            u.shield = 300;
            areaEffect(ux, uy, u.team, .{ .r = 3200, .dmg = 220 }, null);
        },
        16 => areaEffect(ux, uy, u.team, .{ .r = 4800, .dmg = 150, .stun = 20 }, null), // electro wizard
        18 => { // barbarian barrel: the barrel rolls a second time, the barbarian heals half of its damage
            const f: i64 = if (u.team == 0) 1 else -1;
            const dealt = rollDamage(u.team, ux, uy, f, 4800, 2080, 232, 116);
            u.hp = @intCast(@min(@as(u32, u.stats.hp), @as(u32, u.hp) + dealt / 2));
        },
        else => {},
    }
}

fn tickUnit(u: *Unit) void {
    const ldx: i64 = @as(i64, u.x) - @as(i64, u.prev_x); // how it moved last tick
    const ldy: i64 = @as(i64, u.y) - @as(i64, u.prev_y);
    u.prev_x = u.x;
    u.prev_y = u.y;
    if (u.hp == 0) return;
    // little prince: a step puts his fast shooting back to the slow start
    if (u.stats.champ == CH_PRINCE and (ldx != 0 or ldy != 0)) u.rapid = 0;
    heroTick(u);
    champTick(u);
    // dashing / digging / hiding: he does nothing else
    if ((u.stats.champ == CH_GOLD or u.stats.champ == CH_MINER or u.stats.champ == CH_BOSS) and u.ab_left > 0) {
        _ = stepKnock(u);
        return;
    }
    evoTick(u);
    u.has_tgt = false; // set again below by a unit that burns a beam (inferno dragon)

    // cannon cart: at half hp or less it turns into its building form and stays where it is
    if (u.stats.half_form) |hf| {
        if (@as(u32, u.hp) * 2 <= @as(u32, u.stats.hp)) {
            u.stats = hf;
            u.state = .walk;
            u.deploy = 3;
            u.kb_x = 0;
            u.kb_y = 0;
            u.slow_ticks = 0;
            u.charge_dist = 0;
            u.lock_id = 0;
            u.atk_cd = 0;
        }
    }

    if (inRage(u.x, u.y, u.team)) {
        u.rage_left = rage_linger;
    } else if (u.rage_left > 0) {
        u.rage_left -= 1;
    }
    u.rage = u.rage_left > 0;
    if (u.pursuit > 0) u.pursuit -= 1;
    if (u.curse_ticks > 0) u.curse_ticks -= 1;
    if (u.parry_cd > 0) u.parry_cd -= 1;
    if (u.hide_ticks > 0) u.hide_ticks -= 1;
    if (u.ench_left > 0) {
        u.ench_left -= 1;
        if (u.ench_left == 0) u.ench_src = 0;
    }

    if (u.deploy > 0) {
        u.deploy -= 1;
        if (u.kb_rate > 0) _ = stepKnock(u); // a shove (not a plain knockback) goes on under the ground
        // a miner digs instead of the normal wait: underground nothing can hit it and it pushes nobody
        u.state = if (u.stats.dig_ticks > 0 and u.deploy > 0) .invulnerable else if (u.stats.stealth == 1) .invisible else .walk;
        if (u.deploy == 0 and u.stats.spawn_damage > 0) {
            areaEffect(@intCast(u.x), @intCast(u.y), u.team, .{ .r = u.stats.spawn_radius, .dmg = u.stats.spawn_damage, .slow = u.stats.spawn_slow, .stun = u.stats.spawn_stun, .knock = u.stats.knockback }, u.stats);
            const sr: i64 = u.stats.spawn_radius;
            for (&towers) |*t| {
                if (t.hp == 0 or t.team == u.team) continue;
                if (distSqToTower(u.x, u.y, t) > sr * sr) continue;
                t.hp -|= u.stats.tower_damage;
                if (u.stats.spawn_slow > t.slow) t.slow = u.stats.spawn_slow;
                if (u.stats.spawn_stun > t.stun) t.stun = u.stats.spawn_stun;
            }
        }
        if (u.deploy == 0 and u.stats.spawn_heal > 0) healAround(u, u.stats.spawn_heal, u.stats.aura_radius);
        if (u.deploy == 0 and u.stats.evo != 0) evoDeploy(u);
        return;
    }

    // knocked back: slides 400 units per tick (a shove: its own rate) and cannot act meanwhile
    if (stepKnock(u)) return;

    // spirit mid-jump: invulnerable until it lands and explodes
    if (u.state == .invulnerable) {
        if (u.jump_left > 1) {
            const n: i64 = u.jump_left;
            u.x = @intCast(@as(i64, u.x) + @divTrunc(@as(i64, u.jx) - @as(i64, u.x), n));
            u.y = @intCast(@as(i64, u.y) + @divTrunc(@as(i64, u.jy) - @as(i64, u.y), n));
            u.jump_left -= 1;
        } else if (u.stats.dash_min > 0) {
            // bandit lands next to her target and hits it for double damage
            u.x = u.jx;
            u.y = u.jy;
            u.state = .walk;
            u.leap_cool = 60;
            for (units[0..unit_count]) |*o| {
                if (o.id == u.lock_id and o.hp != 0 and o.team != u.team) dealDamage(o, u.stats.damage *| 2);
            }
        } else {
            explode(u);
        }
        return;
    }

    // a jumping unit above the river cannot turn or attack until it has landed on the far bank
    const over_col: usize = u.x / units_tile;
    const over_row: usize = 31 - u.y / units_tile;
    if (u.stats.can_jump == 1 and over_col < 18 and over_row < 32 and field[over_row][over_col] == .river) {
        if (u.fly_dx == 0 and u.fly_dy == 0) {
            var fy: i64 = ldy;
            if (fy == 0) fy = if (u.team == 0) 60 else -60;
            var fx: i64 = ldx;
            const ay: i64 = if (fy < 0) -fy else fy;
            if (fx > ay) fx = ay;
            if (fx < -ay) fx = -ay;
            u.fly_dx = @intCast(fx);
            u.fly_dy = @intCast(fy);
        }
        u.state = .walk;
        const hx: i64 = u.fly_dx;
        const hy: i64 = u.fly_dy;
        const len: i64 = @intCast(isqrt(@intCast(hx * hx + hy * hy)));
        const gx = std.math.clamp(@as(i64, u.x) + @divTrunc(hx * 3200, len), 0, 18 * units_tile - 1);
        const gy = std.math.clamp(@as(i64, u.y) + @divTrunc(hy * 3200, len), 0, 32 * units_tile - 1);
        moveToward(u, @intCast(gx), @intCast(gy));
        return;
    }
    u.fly_dx = 0;
    u.fly_dy = 0;

    if (u.slow_ticks > 0) u.slow_ticks -= 1;
    if (u.slow_ticks == 0) u.slow_pct = 0;
    if (u.cool > 0) u.cool -= 1;

    if (u.stats.life_sec != 0 and tick_no % 20 == 0) {
        const lose: u16 = @intCast((@as(u32, u.stats.hp) + u.stats.life_sec - 1) / u.stats.life_sec);
        u.hp -|= lose;
        if (u.hp == 0) return;
    }

    if (u.stun_ticks > 0) {
        u.stun_ticks -= 1;
        u.state = .stun;
        u.ramp_ticks = 0;
        u.charge_dist = 0;
        u.leap_wind = 0;
        u.pre_wind = 0;
        if (u.stats.reset_on_stun == 1) u.reset_cd = true;
        return;
    }

    // periodic spawner / elixir producer; a goblin hut works only while an enemy is near, an egg hatches once
    if (u.stats.spawn_unit != null or u.stats.gen_elixir > 0) {
        if (u.spawn_cd > 0) {
            u.spawn_cd -= 1;
        } else if (u.stats.spawn_near == 0 or enemyWithin(u, u.stats.spawn_near)) {
            if (u.stats.gen_elixir > 0) elixir[u.team] = @min(elixir_max, elixir[u.team] +| u.stats.gen_elixir);
            if (u.stats.spawn_unit) |su| {
                if (u.stats.is_building == 1) {
                    spawnGroup(su, u.stats.spawn_count, u.x, u.y, u.team, 10, 0);
                } else {
                    const first = unit_count;
                    spawnRing(su, u.stats.spawn_count, u.x, u.y, u.stats.size, u.team, 10);
                    if (u.stats.evo == EVO_WITCH) {
                        for (units[first..unit_count]) |*q| q.owner = u.id;
                    }
                }
            }
            u.spawn_cd = u.stats.spawn_every;
            if (u.stats.expire_spawn == 1) u.hp = 0;
        }
    }
    if (u.stats.rider != null) riderFire(u);
    if (u.stats.enchant_max > 0) runeEnchant(u);
    if (u.stats.hook_ticks > 0) {
        if (u.hook_cd > 0) {
            u.hook_cd -= 1;
        } else if (u.state != .attack and hookPull(u)) {
            u.hook_cd = u.stats.hook_ticks;
        }
    }
    if (u.stats.aura_heal > 0 and u.state == .attack) {
        if (u.aura_cd > 0) {
            u.aura_cd -= 1;
        } else {
            u.aura_cd = u.stats.aura_every;
            healAround(u, u.stats.aura_heal, u.stats.aura_radius);
        }
    }
    if (u.hp == 0) return;

    // leap: wind up, fly for 4 ticks, land with double area damage and knockback
    if (u.leap_cool > 0) u.leap_cool -= 1;
    if (u.leap_fly > 0) {
        const fn_left: i64 = u.leap_fly;
        u.x = @intCast(@as(i64, u.x) + @divTrunc(@as(i64, u.leap_x) - @as(i64, u.x), fn_left));
        u.y = @intCast(@as(i64, u.y) + @divTrunc(@as(i64, u.leap_y) - @as(i64, u.y), fn_left));
        u.leap_fly -= 1;
        if (u.leap_fly == 0) {
            u.leap_cool = 100;
            const leap_dmg: u16 = u.stats.damage *| 2;
            areaEffect(u.x, u.y, u.team, .{ .r = u.stats.splash, .dmg = leap_dmg, .knock = 1600 }, u.stats);
            const lr: i64 = u.stats.splash;
            for (&towers) |*t| {
                if (t.hp == 0 or t.team == u.team) continue;
                if (distSqToTower(u.x, u.y, t) <= lr * lr) t.hp -|= leap_dmg;
            }
        }
        return;
    }
    if (u.leap_wind > 0) {
        u.leap_wind -= 1;
        u.state = .walk;
        if (u.leap_wind == 0) u.leap_fly = leap_air_ticks;
        return;
    }
    // pause before a spirit's jump or the bandit's dash; then it re-aims at where the target is now and goes untouchable
    if (u.pre_wind > 0) {
        u.pre_wind -= 1;
        u.state = .walk;
        if (u.pre_wind == 0) {
            for (units[0..unit_count]) |*o| {
                if (u.lock_id == 0 or o.id != u.lock_id or o.hp == 0 or o.team == u.team or o.state == .invulnerable) continue;
                if (u.stats.dash_min > 0) {
                    const ex = @as(i64, o.x) - @as(i64, u.x);
                    const ey = @as(i64, o.y) - @as(i64, u.y);
                    const ed: i64 = @intCast(isqrt(@intCast(ex * ex + ey * ey)));
                    if (ed > 1000) {
                        const lx = @as(i64, o.x) - @divTrunc(ex * 1000, ed);
                        const ly = @as(i64, o.y) - @divTrunc(ey * 1000, ed);
                        if (walkable(u, lx, ly)) {
                            u.jx = @intCast(lx);
                            u.jy = @intCast(ly);
                        }
                    }
                } else {
                    u.jx = o.x;
                    u.jy = o.y;
                }
            }
            u.state = .invulnerable;
        }
        return;
    }
    if (u.stats.leap_ticks > 0 and u.leap_cool == 0) {
        if (findAggro(u)) |lo_target| {
            const ex = @as(i64, lo_target.x) - @as(i64, u.x);
            const ey = @as(i64, lo_target.y) - @as(i64, u.y);
            const ed2 = ex * ex + ey * ey;
            const lm: i64 = u.stats.leap_min;
            if (lo_target.stats.fly == 0 and ed2 >= lm * lm) {
                const ed: i64 = @intCast(isqrt(@intCast(ed2)));
                u.leap_x = @intCast(@as(i64, lo_target.x) - @divTrunc(ex * 1200, ed));
                u.leap_y = @intCast(@as(i64, lo_target.y) - @divTrunc(ey * 1200, ed));
                u.leap_wind = u.stats.leap_ticks;
                u.state = .walk;
                return;
            }
        }
    }

    // dash: a ground enemy 3..6 tiles away -> she is untouchable until she lands on it
    if (u.stats.dash_min > 0 and u.leap_cool == 0) {
        if (lockedTarget(u) orelse findAggro(u)) |o| {
            const ex = @as(i64, o.x) - @as(i64, u.x);
            const ey = @as(i64, o.y) - @as(i64, u.y);
            const ed2 = ex * ex + ey * ey;
            const dmin: i64 = u.stats.dash_min;
            const dmax: i64 = u.stats.dash_max;
            if (o.stats.fly == 0 and ed2 >= dmin * dmin and ed2 <= dmax * dmax) {
                const ed: i64 = @intCast(isqrt(@intCast(ed2)));
                const lx = @as(i64, o.x) - @divTrunc(ex * 1000, ed);
                const ly = @as(i64, o.y) - @divTrunc(ey * 1000, ed);
                if (walkable(u, lx, ly)) {
                    u.pre_wind = dash_pre_ticks;
                    u.state = .walk;
                    u.jump_left = dash_ticks;
                    u.jx = @intCast(lx);
                    u.jy = @intCast(ly);
                    u.lock_id = o.id;
                    return;
                }
            }
        }
    }

    // a unit that has started hitting a unit keeps hitting it (or runs after it inside the aggro zone)
    // until it dies or is out of the aggro zone for a tick; only then it looks around again
    var target: Target = .none;
    var chase: ?*Unit = null;
    if (u.lock_id != 0) {
        if (lockedTarget(u)) |lo| {
            // a swing that has begun is not given up because the target stepped a little away, and a unit that
            // has just been hitting it starts the next swing a bit before the target is back in plain reach
            var slack: i64 = 0;
            if (u.state == .attack and u.committed) {
                slack = swing_hold;
            } else if (u.pursuit > 0) {
                slack = chase_engage;
            }
            if (unitReachD2(u, lo, attackReach(u) + slack) != null) {
                target = .{ .unit = lo };
            } else {
                chase = lo;
            }
        } else {
            u.lock_id = 0;
        }
    }
    if (u.lock_id == 0) target = pickTarget(u);

    switch (target) {
        .none => {},
        .tower => |t| {
            u.lock_id = 0;
            u.hide_ticks = u.stats.stealth_delay;
            if (u.stats.suicide == 1) {
                u.pre_wind = spirit_pre_ticks;
                u.state = .walk;
                u.jump_left = jump_ticks;
                u.jx = u.x;
                u.jy = u.y;
                return;
            }
            if (u.stats.ramp_dmg2 != 0) {
                u.has_tgt = true;
                u.tgt_x = t.x;
                u.tgt_y = t.y;
                if (u.ramp_key != @intFromPtr(t)) {
                    u.ramp_key = @intFromPtr(t);
                    u.ramp_ticks = 0;
                } else {
                    u.ramp_ticks +|= 1;
                }
            }
            if (u.state != .attack) {
                u.state = .attack;
                u.atk_cd = if (u.reset_cd) hitTicks(u) else @max(u.stats.first_hit_ticks, u.cool);
                u.reset_cd = false;
            }
            if (u.atk_cd > 0) {
                if (u.slow_ticks == 0 or tick_no % 10 < 7) u.atk_cd -= 1;
                if (u.rage and tick_no % 10 < 3 and u.atk_cd > 0) u.atk_cd -= 1;
            } else if (u.stats.boomerang == 1 and axeActive(u.id)) {
                return; // the axe is not back yet: wait for it (the hit speed has run out meanwhile)
            } else {
                u.atk_cd = hitTicks(u);
                u.cool = hitTicks(u);
                attackTower(u, t);
            }
            return;
        },
        .unit => |o| {
            if (u.stats.suicide == 1) {
                u.pre_wind = spirit_pre_ticks;
                u.state = .walk;
                u.lock_id = o.id;
                u.jump_left = jump_ticks;
                u.jx = o.x;
                u.jy = o.y;
                return;
            }
            u.lock_id = o.id;
            u.hide_ticks = u.stats.stealth_delay;
            u.pursuit = pursuit_ticks;
            if (u.stats.ramp_dmg2 != 0) {
                u.has_tgt = true;
                u.tgt_x = o.x;
                u.tgt_y = o.y;
                u.evo_a = 0;
                if (u.ramp_key != o.id) {
                    u.ramp_key = o.id;
                    // evolved inferno dragon keeps its stage on the next troop
                    if (u.stats.evo != EVO_INFERNO) u.ramp_ticks = 0;
                } else {
                    u.ramp_ticks +|= 1;
                }
            }
            if (u.state != .attack) {
                u.state = .attack;
                u.atk_cd = if (u.reset_cd) hitTicks(u) else @max(u.stats.first_hit_ticks, u.cool);
                u.reset_cd = false;
                u.committed = true;
            }
            if (u.atk_cd > 0) {
                if (u.slow_ticks == 0 or tick_no % 10 < 7) u.atk_cd -= 1;
                if (u.rage and tick_no % 10 < 3 and u.atk_cd > 0) u.atk_cd -= 1;
            } else if (u.stats.boomerang == 1 and axeActive(u.id)) {
                return; // the axe is not back yet: wait for it (the hit speed has run out meanwhile)
            } else {
                u.atk_cd = hitTicks(u);
                u.cool = hitTicks(u);
                u.committed = false;
                attackUnit(u, o);
            }
            return;
        },
    }
    if (u.stats.evo == EVO_INFERNO) {
        // the stage is kept for 7 s without a target
        u.evo_a +|= 1;
        if (u.evo_a > 140) u.ramp_ticks = 0;
    } else {
        u.ramp_ticks = 0;
    }
    u.state = if (u.stats.stealth == 1 and u.hide_ticks == 0) .invisible else .walk;
    if (u.stats.is_building == 1) return;

    if (chase orelse findAggro(u)) |o| {
        u.lock_id = o.id; // aggro: it stays on this one until it dies or leaves the aggro zone
        const ox = u.x;
        const oy = u.y;
        var goal_x: u32 = o.x;
        var goal_y: u32 = o.y;
        if (bridgeGoal(u, o.x, o.y)) |bg| {
            goal_x = bg[0];
            goal_y = bg[1];
        }
        const chase_goal = aroundBlockers(u, goal_x, goal_y);
        // a straight way that is not walkable (water, a tower) is not tried: the unit takes the lane path this tick
        // and the next ones, instead of stepping at the obstacle and being refused every other tick
        if (u.stats.fly == 1 or lineClear(u, chase_goal[0], chase_goal[1])) {
            moveToward(u, chase_goal[0], chase_goal[1]);
            if (walkable(u, @as(i64, u.x), @as(i64, u.y))) {
                u.has_tgt = false;
                return;
            }
            u.x = ox;
            u.y = oy;
        }
    }

    // flyers ignore the grid and the lanes: straight to the nearest enemy tower (nothing can block them)
    if (u.stats.fly == 1) {
        var near_tower: ?*Tower = null;
        var near_tower_d2: i64 = std.math.maxInt(i64);
        for (&towers) |*t| {
            if (t.hp == 0 or t.team == u.team) continue;
            const fd2 = distSqToTower(u.x, u.y, t);
            if (fd2 < near_tower_d2) {
                near_tower_d2 = fd2;
                near_tower = t;
            }
        }
        u.has_tgt = false;
        if (near_tower) |t| moveToward(u, t.x, t.y);
        return;
    }

    const col: usize = u.x / units_tile;
    const row: usize = 31 - u.y / units_tile;

    // the path tables are built for team 0 on the left half: mirror the unit into that frame. A unit keeps to the lane
    // of the half it stands on (see tables_lane: the far princess tower is not its goal)
    const flip_v = u.team == 1;
    const fr = frameFor(u, col, row, col >= 9);
    const flip_h = fr.flip_h;
    const mask = fr.mask;
    var cy = fr.cy;
    var cx = fr.cx;
    const table = fr.table;
    const lo = fr.lo;
    const hi = fr.hi;

    // inside a tower the path table has no way out (flyers cross towers): head straight for the nearest enemy tower
    if (table[cy][cx] == std.math.maxInt(u16)) {
        var near: ?*Tower = null;
        var near_d2: i64 = std.math.maxInt(i64);
        for (&towers) |*t| {
            if (t.hp == 0 or t.team == u.team) continue;
            const td2 = distSqToTower(u.x, u.y, t);
            if (td2 < near_d2) {
                near_d2 = td2;
                near = t;
            }
        }
        if (near) |t| moveToward(u, t.x, t.y);
        return;
    }

    // the 8-direction grid path gives the way; the unit does not have to visit every cell centre,
    // it walks to the farthest of the next look_steps cells that it can reach in a straight line
    var target_x: u32 = @intCast(col * units_tile + units_tile / 2);
    var target_y: u32 = @intCast((31 - row) * units_tile + units_tile / 2);
    var k: usize = 0;
    while (k < look_steps) : (k += 1) {
        const nx = nextStep(table, mask, cy, cx, lo, hi);
        if (nx[0] == cy and nx[1] == cx) break;
        cy = nx[0];
        cx = nx[1];
        const wr = if (flip_v) 31 - cy else cy;
        const wc = if (flip_h) 17 - cx else cx;
        const px: u32 = @intCast(wc * units_tile + units_tile / 2);
        const py: u32 = @intCast((31 - wr) * units_tile + units_tile / 2);
        if (k > 0) {
            // every point of the straight line to that cell has to be walkable for this unit
            const lx: i64 = @as(i64, px) - @as(i64, u.x);
            const ly: i64 = @as(i64, py) - @as(i64, u.y);
            const ld: i64 = @intCast(isqrt(@intCast(lx * lx + ly * ly)));
            const ln: i64 = @divTrunc(ld, 320) + 1;
            var li: i64 = 1;
            var clear = true;
            while (li <= ln) : (li += 1) {
                if (!walkable(u, @as(i64, u.x) + @divTrunc(lx * li, ln), @as(i64, u.y) + @divTrunc(ly * li, ln))) {
                    clear = false;
                    break;
                }
            }
            if (!clear) break;
        }
        target_x = px;
        target_y = py;
    }
    u.has_tgt = false;
    if (u.stats.can_jump == 0) pathSteer(u, &target_x, &target_y, flip_h);
    const walk_goal = aroundBlockers(u, target_x, target_y);
    moveToward(u, walk_goal[0], walk_goal[1]);
}

// a rounded rectangle (hx, hy half extents, centre cx, cy) is solid for a round body of radius rc:
// the body is pushed out of it, and a body that ended up inside (squeezed by others, dropped
// next to it, ...) is thrown out through the nearest wall
fn pushOutOfBox(u: *Unit, cx: i64, cy: i64, hx: i64, hy: i64, rc: i64) void {
    const cr: i64 = @min(box_corner, @min(hx, hy));
    const left: i64 = cx - (hx - cr);
    const right: i64 = cx + (hx - cr);
    const bottom: i64 = cy - (hy - cr);
    const top: i64 = cy + (hy - cr);
    const rr: i64 = rc + cr;
    const ux: i64 = u.x;
    const uy: i64 = u.y;

    if (ux >= left and ux <= right and uy >= bottom and uy <= top) {
        const cand = [4][2]i64{
            .{ left - rr, uy },
            .{ right + rr, uy },
            .{ ux, bottom - rr },
            .{ ux, top + rr },
        };
        const pen = [4]i64{ ux - left, right - ux, uy - bottom, top - uy };
        var used = [4]bool{ false, false, false, false };
        var n: usize = 0;
        while (n < 4) : (n += 1) {
            var best: usize = 4;
            var best_pen: i64 = std.math.maxInt(i64);
            for (0..4) |k| {
                if (!used[k] and pen[k] < best_pen) {
                    best_pen = pen[k];
                    best = k;
                }
            }
            if (best == 4) return;
            used[best] = true;
            if (walkable(u, cand[best][0], cand[best][1])) {
                u.x = @intCast(cand[best][0]);
                u.y = @intCast(cand[best][1]);
                return;
            }
        }
        return;
    }

    const px = std.math.clamp(ux, left, right);
    const py = std.math.clamp(uy, bottom, top);
    const dx = ux - px;
    const dy = uy - py;
    const d2 = dx * dx + dy * dy;
    if (d2 >= rr * rr) return;
    const d: i64 = @intCast(isqrt(@intCast(d2)));
    if (d == 0) return;
    const push = rr - d;
    const nx = ux + @divTrunc(dx * push, d);
    const ny = uy + @divTrunc(dy * push, d);
    if (walkable(u, nx, ny)) {
        u.x = @intCast(nx);
        u.y = @intCast(ny);
    } else if (walkable(u, nx, uy)) {
        u.x = @intCast(nx);
    } else if (walkable(u, ux, ny)) {
        u.y = @intCast(ny);
    }
}

// towers and buildings (cannon) are solid for walking units; flyers pass over them
fn pushFromSolids() void {
    for (units[0..unit_count]) |*u| {
        if (u.hp == 0 or u.stats.fly == 1 or u.stats.is_building == 1) continue;
        if (u.state == .invulnerable) continue;
        // how far a walking body keeps away from a tower wall: never more than the unit can still
        // attack across, so a unit pushed out of the wall can always keep hitting the tower
        var reach: i64 = @as(i64, u.stats.range) - 200;
        if (u.stats.size > 800) reach += @as(i64, u.stats.size) - 500;
        const rc: i64 = @max(0, @min(@as(i64, u.stats.size), reach));
        for (&towers) |*t| {
            if (t.hp == 0) continue;
            pushOutOfBox(u, @as(i64, t.x), @as(i64, t.y), t.half, t.half, rc);
        }
        const body: i64 = u.stats.size;
        for (units[0..unit_count]) |*b| {
            if (b.hp == 0 or b.stats.is_building == 0) continue;
            pushOutOfBox(u, @as(i64, b.x), @as(i64, b.y), boxHalfX(b.stats), boxHalfY(b.stats), body);
        }
    }
}

fn pushBack(u: *Unit) void {
    const size: u32 = u.stats.size;
    const w: u32 = 18 * units_tile;
    const h: u32 = 32 * units_tile;
    u.x = std.math.clamp(u.x, size, w - size);
    u.y = std.math.clamp(u.y, size, h - size);
    if (walkable(u, @as(i64, u.x), @as(i64, u.y))) return;
    if (walkable(u, @as(i64, u.x), @as(i64, u.prev_y))) {
        u.y = u.prev_y;
    } else if (walkable(u, @as(i64, u.prev_x), @as(i64, u.y))) {
        u.x = u.prev_x;
    } else {
        u.x = u.prev_x;
        u.y = u.prev_y;
    }
}

fn removeDead() void {
    var w: usize = 0;
    for (0..unit_count) |i| {
        if (units[i].hp != 0) {
            units[w] = units[i];
            w += 1;
        }
    }
    unit_count = w;
}

pub const Projectile = struct { ox: u32, oy: u32, tx: u32, ty: u32, total: u16, left: u16, team: u8, kind: Kind, bounced: bool = false };

pub var projectiles: [16]Projectile = undefined;
pub var projectile_count: usize = 0;

// a strip `len` long and 2 * hw wide from (x0, y0) forwards (f = +1 / -1 along y): ground troops and towers in it
// take damage; returns the damage done to troops
fn rollDamage(team: u8, x0: i64, y0: i64, f: i64, len: i64, hw: i64, dmg: u16, tdmg: u16) u32 {
    var total: u32 = 0;
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team == team or o.state == .invulnerable or hidden(o) or o.stats.fly == 1) continue;
        const sz: i64 = o.stats.size;
        const dx = @as(i64, o.x) - x0;
        const dy = (@as(i64, o.y) - y0) * f;
        if (dx > hw + sz or dx < -(hw + sz) or dy < -sz or dy > len + sz) continue;
        dealDamage(o, dmg);
        total +|= dmg;
    }
    for (&towers) |*t| {
        if (t.hp == 0 or t.team == team) continue;
        const dx = @as(i64, t.x) - x0;
        const dy = (@as(i64, t.y) - y0) * f;
        if (dx > hw + t.half or dx < -(hw + t.half) or dy < -t.half or dy > len + t.half) continue;
        t.hp -|= @as(u32, tdmg);
    }
    return total;
}

fn rollBarrel(stats: *const UnitStats, wx: u32, wy: u32, team: u8) void {
    const f: i64 = if (team == 0) 1 else -1;
    const len: i64 = stats.roll;
    _ = rollDamage(team, @as(i64, wx), @as(i64, wy), f, len, @as(i64, stats.splash), stats.damage, stats.tower_damage);
    // the barbarian comes out where the barrel stops; not in the river: on the bank beyond it
    var ey: i64 = @as(i64, wy) + f * len;
    const tile = @divTrunc(ey, units_tile);
    if (tile == 15 or tile == 16) ey = (if (f > 0) @as(i64, 17) else @as(i64, 14)) * units_tile + units_tile / 2;
    ey = @max(@as(i64, 1600), @min(@as(i64, 49600), ey));
    if (stats.companion) |c| spawnGroup(c, stats.companion_count, wx, @intCast(ey), team, 5, 0);
}

// ---------------------------------------------------------------- update 19: the spells that last
// A zone is a spell that is still at work on the ground: it waits `wait` ticks, then pulses `pulses` times, one pulse
// every `period` ticks (the first one when `phase` has run down). Part of the snapshot, so the rollback sees it.
pub const Zone = struct {
    x: i64,
    y: i64,
    team: u8,
    // the card (index in unit_defs) whose picture the client draws
    card: u8,
    spell: u8,
    wait: u8,
    phase: u8,
    period: u8,
    pulses: u8,
    left: u16,
    total: u16,
    r: i64,
    stats: *const UnitStats,
    // vines: the three that were chosen (unit ids, 0 = none)
    chosen: bool = false,
    ids: [3]u32 = .{ 0, 0, 0 },
};
pub var zones: [24]Zone = undefined;
pub var zone_count: usize = 0;

// the card played last by each team: what a Mirror plays
pub var last_card: [2]?*const UnitStats = .{ null, null };

fn kindOf(stats: *const UnitStats) u8 {
    for (unit_defs, 0..) |d, i| {
        if (d.stats == stats) return @intCast(i);
    }
    return 0;
}

fn kindFromStats(stats: *const UnitStats) Kind {
    const k: Kind = @fromBackingInt(kindOf(stats));
    return k;
}

fn addZone(stats: *const UnitStats, wx: u32, wy: u32, team: u8, wait: u8, phase: u8, period: u8, pulses: u8) void {
    if (zone_count >= zones.len) return;
    const total: u16 = @as(u16, wait) + @as(u16, phase) + @as(u16, period) * @as(u16, pulses -| 1) + 2;
    zones[zone_count] = .{
        .x = wx,
        .y = wy,
        .team = team,
        .card = kindOf(stats),
        .spell = stats.spell,
        .wait = wait,
        .phase = phase,
        .period = period,
        .pulses = pulses,
        .left = total,
        .total = total,
        .r = stats.splash,
        .stats = stats,
    };
    zone_count += 1;
}

// only a picture on the ground for `ticks` ticks (the lightning, the log, a spell that goes off at once)
fn addFx(stats: *const UnitStats, wx: u32, wy: u32, team: u8, ticks: u8) void {
    if (zone_count >= zones.len) return;
    zones[zone_count] = .{
        .x = wx,
        .y = wy,
        .team = team,
        .card = kindOf(stats),
        .spell = SP_FX,
        .wait = 0,
        .phase = 0,
        .period = 1,
        .pulses = ticks,
        .left = ticks,
        .total = ticks,
        .r = stats.splash,
        .stats = stats,
    };
    zone_count += 1;
}

fn inZone(z: *const Zone, x: u32, y: u32) bool {
    const dx = @as(i64, x) - z.x;
    const dy = @as(i64, y) - z.y;
    return dx * dx + dy * dy <= z.r * z.r;
}

fn zoneHitTowers(z: *const Zone, tdmg: u16) void {
    for (&towers) |*t| {
        if (t.hp == 0 or t.team == z.team) continue;
        if (distSqToTower(@intCast(z.x), @intCast(z.y), t) > z.r * z.r) continue;
        t.hp -|= tdmg;
    }
}

// damage to every enemy in the zone; bld_x10 = what buildings take in tenths of the damage (10 = the same)
fn zoneHit(z: *const Zone, ground_only: bool, bld_x10: u32, dmg: u16, tdmg: u16) void {
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team == z.team or o.state == .invulnerable) continue;
        if (ground_only and o.stats.fly == 1) continue;
        if (!inZone(z, o.x, o.y)) continue;
        var d: u16 = dmg;
        if (o.stats.is_building == 1 and bld_x10 != 10) d = @intCast(@min(@as(u32, 65535), @divTrunc(@as(u32, dmg) * bld_x10, 10)));
        dealDamage(o, d);
    }
    zoneHitTowers(z, tdmg);
}

// slows the troops in the zone by `pct` percent for `ticks` ticks
fn zoneSlow(z: *const Zone, ground_only: bool, ticks: u8, pct: u8) void {
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team == z.team or o.state == .invulnerable or o.stats.is_building == 1) continue;
        if (ground_only and o.stats.fly == 1) continue;
        if (!inZone(z, o.x, o.y)) continue;
        // a plain slow (30%) that is already on is not made weaker
        if (o.slow_ticks == 0 or o.slow_pct != 0) o.slow_pct = pct;
        if (ticks > o.slow_ticks) o.slow_ticks = ticks;
    }
    if (ground_only) return;
    for (&towers) |*t| {
        if (t.hp == 0 or t.team == z.team) continue;
        if (distSqToTower(@intCast(z.x), @intCast(z.y), t) > z.r * z.r) continue;
        if (ticks > t.slow) t.slow = ticks;
    }
}

// goblin curse: whatever is in it and does not spawn anything when it dies comes back as a goblin of the caster
fn zoneCurse(z: *const Zone) void {
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team == z.team or o.state == .invulnerable or o.stats.is_building == 1 or o.stats.death_spawn != null) continue;
        if (!inZone(z, o.x, o.y)) continue;
        if (o.curse_ticks < 30) o.curse_ticks = 30;
        o.curse_team = z.team;
        o.curse_goblin = true;
    }
}

// vines: the first pulse picks the three with the most hp, every pulse hurts them and keeps them held
fn zoneVines(z: *Zone) void {
    const st = z.stats;
    if (!z.chosen) {
        z.chosen = true;
        var n: usize = 0;
        while (n < 3) : (n += 1) {
            var best: u32 = 0;
            var best_hp: u16 = 0;
            for (units[0..unit_count]) |*o| {
                if (o.hp == 0 or o.team == z.team or o.state == .invulnerable) continue;
                if (!inZone(z, o.x, o.y)) continue;
                var taken = false;
                for (z.ids) |id| {
                    if (id == o.id) taken = true;
                }
                if (taken) continue;
                if (best == 0 or o.hp > best_hp) {
                    best = o.id;
                    best_hp = o.hp;
                }
            }
            z.ids[n] = best;
        }
    }
    for (z.ids) |id| {
        if (id == 0) continue;
        for (units[0..unit_count]) |*o| {
            if (o.id != id or o.hp == 0) continue;
            dealDamage(o, st.damage);
            if (o.stats.is_building == 0 and o.stun_ticks < st.stun) o.stun_ticks = st.stun;
        }
    }
}

// void: every pulse the damage depends on how many enemies are in it
fn zoneVoid(z: *const Zone) void {
    var n: u32 = 0;
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team == z.team or o.state == .invulnerable) continue;
        if (inZone(z, o.x, o.y)) n += 1;
    }
    for (&towers) |*t| {
        if (t.hp == 0 or t.team == z.team) continue;
        if (distSqToTower(@intCast(z.x), @intCast(z.y), t) <= z.r * z.r) n += 1;
    }
    const dmg: u16 = if (n <= 1) 696 else if (n <= 4) 307 else 153;
    const tdmg: u16 = if (n <= 1) 97 else if (n <= 4) 51 else 35;
    zoneHit(z, false, 10, dmg, tdmg);
}

// graveyard: twelve places on the rim of the ring; the skeleton comes up on the first one that can be walked on
const ring12 = [12][2]i64{
    .{ 1024, 0 },    .{ 887, 512 },   .{ 512, 887 },   .{ 0, 1024 },
    .{ -512, 887 },  .{ -887, 512 },  .{ -1024, 0 },   .{ -887, -512 },
    .{ -512, -887 }, .{ 0, -1024 },   .{ 512, -887 },  .{ 887, -512 },
};

fn zoneGraveyard(z: *const Zone) void {
    if (unit_count >= units.len) return;
    const probe = Unit.init(&skeletons, 0, 0, z.team);
    var k: usize = 0;
    while (k < 12) : (k += 1) {
        const idx = (@as(usize, z.pulses) * 5 + k) % 12;
        const px = std.math.clamp(z.x + @divTrunc(ring12[idx][0] * z.r, 1024), 800, 18 * units_tile - 800);
        const py = std.math.clamp(z.y + @divTrunc(ring12[idx][1] * z.r, 1024), 800, 32 * units_tile - 800);
        if (walkable(&probe, px, py)) {
            spawnGroup(&skeletons, 1, @intCast(px), @intCast(py), z.team, 5, 0);
            return;
        }
    }
}

fn zonePulse(z: *Zone) void {
    const st = z.stats;
    switch (z.spell) {
        SP_VOLLEYS => zoneHit(z, false, 10, st.damage, st.tower_damage),
        SP_POISON => {
            zoneSlow(z, false, 25, 15);
            zoneHit(z, false, 10, st.damage, st.tower_damage);
        },
        SP_QUAKE => {
            zoneSlow(z, true, 25, 50);
            zoneHit(z, true, 35, st.damage, st.tower_damage);
        },
        SP_TORNADO => zoneHit(z, false, 10, st.damage, st.tower_damage),
        SP_CURSE => {
            zoneCurse(z);
            zoneHit(z, false, 10, st.damage, st.tower_damage);
        },
        SP_VINES => zoneVines(z),
        SP_VOID => zoneVoid(z),
        SP_GRAVEYARD => zoneGraveyard(z),
        SP_DELIVERY => {
            zoneHit(z, false, 10, st.damage, st.tower_damage);
            if (st.companion) |c| spawnGroup(c, st.companion_count, @intCast(z.x), @intCast(z.y), z.team, 6, 0);
        },
        else => {},
    }
}

// tornado: every tick the troops in it are drawn towards the middle (heavy ones slower), buildings stay
fn zoneTornadoPull(z: *const Zone) void {
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team == z.team or o.state == .invulnerable or o.stats.is_building == 1 or isDigging(o)) continue;
        const dx = z.x - @as(i64, o.x);
        const dy = z.y - @as(i64, o.y);
        const d2 = dx * dx + dy * dy;
        if (d2 > z.r * z.r or d2 <= 400 * 400) continue;
        const d: i64 = @intCast(isqrt(@intCast(d2)));
        const pull: i64 = @min(@as(i64, if (o.stats.weight >= 3) 100 else 220), d - 400);
        nudge(o, @divTrunc(dx * pull, d), @divTrunc(dy * pull, d));
    }
}

fn stepZones() void {
    var i: usize = 0;
    while (i < zone_count) {
        const z = &zones[i];
        var done = false;
        if (z.spell == SP_TORNADO and z.wait == 0) zoneTornadoPull(z);
        if (z.wait > 0) {
            z.wait -= 1;
        } else if (z.spell == SP_FX) {
            if (z.pulses > 0) z.pulses -= 1;
            if (z.pulses == 0) done = true;
        } else if (z.phase == 0) {
            zonePulse(z);
            z.pulses -|= 1;
            z.phase = z.period -| 1;
            if (z.pulses == 0) done = true;
        } else {
            z.phase -= 1;
        }
        if (z.left > 0) z.left -= 1;
        if (done) {
            zone_count -= 1;
            zones[i] = zones[zone_count];
        } else {
            i += 1;
        }
    }
}

// lightning: the three with the most hp (troops, buildings and crown towers alike) in the radius
fn lightning(stats: *const UnitStats, wx: u32, wy: u32, team: u8) void {
    const r: i64 = stats.splash;
    var taken_u: [3]usize = .{ units.len, units.len, units.len };
    var taken_t: [3]usize = .{ towers.len, towers.len, towers.len };
    var n: usize = 0;
    while (n < 3) : (n += 1) {
        var best_hp: u32 = 0;
        var best_u: usize = units.len;
        var best_t: usize = towers.len;
        for (units[0..unit_count], 0..) |*o, i| {
            if (o.hp == 0 or o.team == team or o.state == .invulnerable) continue;
            const dx = @as(i64, o.x) - @as(i64, wx);
            const dy = @as(i64, o.y) - @as(i64, wy);
            if (dx * dx + dy * dy > r * r) continue;
            var skip = false;
            for (taken_u[0..n]) |q| {
                if (q == i) skip = true;
            }
            if (skip) continue;
            if (best_u == units.len and best_t == towers.len or o.hp > best_hp) {
                best_hp = o.hp;
                best_u = i;
                best_t = towers.len;
            }
        }
        for (&towers, 0..) |*t, i| {
            if (t.hp == 0 or t.team == team) continue;
            if (distSqToTower(wx, wy, t) > r * r) continue;
            var skip = false;
            for (taken_t[0..n]) |q| {
                if (q == i) skip = true;
            }
            if (skip) continue;
            if (best_u == units.len and best_t == towers.len or t.hp > best_hp) {
                best_hp = t.hp;
                best_t = i;
                best_u = units.len;
            }
        }
        if (best_u != units.len) {
            taken_u[n] = best_u;
            const o = &units[best_u];
            dealDamage(o, stats.damage);
            if (o.stun_ticks < stats.stun) o.stun_ticks = stats.stun;
        } else if (best_t != towers.len) {
            taken_t[n] = best_t;
            const t = &towers[best_t];
            t.hp -|= stats.tower_damage;
            if (t.stun < stats.stun) t.stun = stats.stun;
        } else break;
    }
    addFx(stats, wx, wy, team, 10);
}

// clone: every friendly troop in the radius gets a copy behind it with 1 hp (a copy is not cloned again)
fn cloneTroops(stats: *const UnitStats, wx: u32, wy: u32, team: u8) void {
    const r: i64 = stats.splash;
    const n = unit_count;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const o = &units[i];
        if (o.hp == 0 or o.team != team or o.clone or o.stats.is_building == 1 or o.stats.champ != 0 or isDigging(o)) continue;
        const dx = @as(i64, o.x) - @as(i64, wx);
        const dy = @as(i64, o.y) - @as(i64, wy);
        if (dx * dx + dy * dy > r * r) continue;
        const before = unit_count;
        const back: i64 = if (team == 0) -800 else 800;
        spawnGroup(o.stats, 1, o.x, o.y, team, 1, back);
        if (unit_count > before) {
            const c = &units[before];
            c.hp = 1;
            c.shield = if (o.stats.shield > 0) 1 else 0;
            c.clone = true;
        }
    }
    addFx(stats, wx, wy, team, 12);
}

// the log: hurts and shoves what is on the ground along its way
fn rollLog(stats: *const UnitStats, wx: u32, wy: u32, team: u8) void {
    const f: i64 = if (team == 0) 1 else -1;
    const len: i64 = stats.roll;
    const hw: i64 = stats.splash;
    _ = rollDamage(team, @as(i64, wx), @as(i64, wy), f, len, hw, stats.damage, stats.tower_damage);
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.team == team or o.state == .invulnerable or hidden(o) or o.stats.fly == 1) continue;
        const sz: i64 = o.stats.size;
        const dx = @as(i64, o.x) - @as(i64, wx);
        const dy = (@as(i64, o.y) - @as(i64, wy)) * f;
        if (dx > hw + sz or dx < -(hw + sz) or dy < -sz or dy > len + sz) continue;
        knockAlong(o, 0, f * 1000, 1000, stats.knockback);
    }
    addFx(stats, wx, wy, team, 14);
}

// the spells that are not one blow
fn applyTimedSpell(stats: *const UnitStats, wx: u32, wy: u32, team: u8) void {
    switch (stats.spell) {
        SP_VOLLEYS => addZone(stats, wx, wy, team, 0, 0, 4, 3),
        SP_POISON => addZone(stats, wx, wy, team, 0, 0, 20, 8),
        SP_QUAKE => addZone(stats, wx, wy, team, 0, 0, 20, 3),
        SP_TORNADO => addZone(stats, wx, wy, team, 0, 10, 10, 2),
        SP_CURSE => addZone(stats, wx, wy, team, 0, 0, 20, 6),
        SP_VINES => addZone(stats, wx, wy, team, 18, 0, 20, 2),
        SP_VOID => addZone(stats, wx, wy, team, 10, 0, 30, 3),
        SP_GRAVEYARD => addZone(stats, wx, wy, team, 44, 0, 10, 18),
        SP_DELIVERY => addZone(stats, wx, wy, team, 20, 0, 1, 1),
        SP_LIGHTNING => lightning(stats, wx, wy, team),
        SP_CLONE => cloneTroops(stats, wx, wy, team),
        else => {},
    }
}

fn applySpell(stats: *const UnitStats, wx: u32, wy: u32, team: u8) void {
    switch (stats.spell) {
        SP_NONE => {},
        SP_LOG => {
            rollLog(stats, wx, wy, team);
            return;
        },
        else => {
            applyTimedSpell(stats, wx, wy, team);
            return;
        },
    }
    // a spell that goes off at once shows a ring on the ground for a moment
    if (stats.projectile == 0 and stats.roll == 0 and stats.rage_zone == 0 and stats.damage > 0) addFx(stats, wx, wy, team, 10);
    if (stats.roll > 0) {
        rollBarrel(stats, wx, wy, team);
        return;
    }
    if (stats.rage_zone > 0 and rage_count < rages.len) {
        rages[rage_count] = .{ .x = wx, .y = wy, .team = team, .left = stats.rage_zone, .total = stats.rage_zone };
        rage_count += 1;
    }
    areaEffect(wx, wy, team, .{ .r = stats.splash, .dmg = stats.damage, .stun = stats.stun, .slow = stats.slow, .knock = stats.knockback }, null);
    // evolved zap: the zone stays and pulses once more, half a tile wider, with the same damage and stun
    if (stats.evo == EVO_ZAP and blast_count < blasts.len) {
        blasts[blast_count] = .{ .x = wx, .y = wy, .team = team, .dmg = stats.damage, .r = @as(i64, stats.splash) + 800, .left = 20, .total = 20, .stun = stats.stun, .tdmg = stats.tower_damage };
        blast_count += 1;
    }
    const r: i64 = stats.splash;
    for (&towers) |*t| {
        if (t.hp == 0 or t.team == team) continue;
        if (distSqToTower(wx, wy, t) > r * r) continue;
        t.hp -|= stats.tower_damage;
        if (stats.stun > t.stun) t.stun = stats.stun;
        if (stats.slow > t.slow) t.slow = stats.slow;
    }
    // the goblin barrel: what is inside comes out where it landed
    if (stats.companion) |c| spawnGroup(c, stats.companion_count, wx, wy, team, 6, 0);
}

// a flying spell that comes down within 2 tiles of a guarding monk goes back, from him to the closest crown tower of
// the one who cast it. true = the spell was taken by the monk (sent back, or ended because nothing is left to hit)
const monk_spell_reach: i64 = 3200;
fn monkBounceSpell(p: Projectile) bool {
    if (p.bounced) return false;
    for (units[0..unit_count]) |*m| {
        if (m.hp == 0 or m.team == p.team or m.stats.champ != CH_MONK or m.ab_left == 0) continue;
        const dx = @as(i64, p.tx) - @as(i64, m.x);
        const dy = @as(i64, p.ty) - @as(i64, m.y);
        if (dx * dx + dy * dy > monk_spell_reach * monk_spell_reach) continue;
        var best: ?*Tower = null;
        var bd: i64 = 0;
        for (&towers) |*t| {
            if (t.hp == 0 or t.team != p.team) continue;
            const tx = @as(i64, t.x) - @as(i64, m.x);
            const ty = @as(i64, t.y) - @as(i64, m.y);
            const d2 = tx * tx + ty * ty;
            if (best == null or d2 < bd) {
                best = t;
                bd = d2;
            }
        }
        const t = best orelse return true;
        if (projectile_count >= projectiles.len) return true;
        const sp: i64 = @divTrunc(@as(i64, unit_defs[@backingInt(p.kind)].stats.projectile) * 4, 3);
        const d: i64 = @intCast(isqrt(@intCast(bd)));
        const left: u16 = @intCast(@max(1, @divTrunc(d + sp - 1, sp)));
        projectiles[projectile_count] = .{ .ox = m.x, .oy = m.y, .tx = t.x, .ty = t.y, .total = left, .left = left, .team = m.team, .kind = p.kind, .bounced = true };
        projectile_count += 1;
        return true;
    }
    return false;
}

fn stepProjectiles() void {
    var i: usize = 0;
    while (i < projectile_count) {
        const p = projectiles[i];
        projectiles[i].left -= 1;
        if (projectiles[i].left == 0) {
            if (!monkBounceSpell(p)) applySpell(unit_defs[@backingInt(p.kind)].stats, p.tx, p.ty, p.team);
            projectile_count -= 1;
            projectiles[i] = projectiles[projectile_count];
        } else {
            i += 1;
        }
    }
}

pub const PlaceResult = enum { ok, bad_position, enemy_side, no_elixir, not_in_hand };

// the last row of the enemy princess tower: when that tower is down, the pocket on its side
// is open for deploying all the way up to here (like in Clash Royale)
const team0_pocket_max_y: i32 = 22;
const team1_pocket_min_y: i32 = 9;

// may `team` drop a troop on this cell right now: own half, plus the pocket next to a
// destroyed enemy princess tower (left half = left tower, right half = right tower)
pub fn canDeploy(team: u8, x: i32, y: i32) bool {
    if (x < 0 or x >= 18 or y < 0 or y >= 32) return false;
    const side: usize = if (x < 9) 0 else 1;
    const own_max: i32 = @intCast(team0_last_y);
    const enemy_min: i32 = @intCast(team1_first_y);
    if (team == 0) {
        if (y <= own_max) return true;
        return towers[side].hp == 0 and y >= enemy_min and y <= team0_pocket_max_y;
    }
    if (y >= enemy_min) return true;
    return towers[2 + side].hp == 0 and y <= own_max and y >= team1_pocket_min_y;
}

// the whole body has to fit: every tile of the footprint must be in the deploy zone and walkable
// (no river, no tower, no map edge), and it must not overlap another building
fn footprintFree(stats: *const UnitStats, team: u8, x: i32, y: i32) bool {
    const anywhere = stats.dig_ticks > 0;
    // footprint of a card dropped on cell (x, y): fw x fh tiles, an even size grows to the right / up
    const x0 = x - @divTrunc(@as(i32, stats.fw) - 1, 2);
    const y0 = y - @divTrunc(@as(i32, stats.fh) - 1, 2);
    const probe = Unit.init(stats, 0, 0, team);
    var gy: i32 = y0;
    while (gy < y0 + @as(i32, stats.fh)) : (gy += 1) {
        var gx: i32 = x0;
        while (gx < x0 + @as(i32, stats.fw)) : (gx += 1) {
            if (!anywhere and !canDeploy(team, gx, gy)) return false;
            const wx: i64 = @as(i64, gx) * units_tile + units_tile / 2;
            const wy: i64 = @as(i64, gy) * units_tile + units_tile / 2;
            if (!walkable(&probe, wx, wy)) return false;
        }
    }
    if (stats.fly == 1) return true;
    for (units[0..unit_count]) |*o| {
        if (o.hp == 0 or o.stats.is_building == 0) continue;
        const bx0: i32 = @intCast(@divTrunc(@as(i64, o.x) - boxHalfX(o.stats), units_tile));
        const by0: i32 = @intCast(@divTrunc(@as(i64, o.y) - boxHalfY(o.stats), units_tile));
        const apart_x = x0 >= bx0 + @as(i32, o.stats.fw) or bx0 >= x0 + @as(i32, stats.fw);
        const apart_y = y0 >= by0 + @as(i32, o.stats.fh) or by0 >= y0 + @as(i32, stats.fh);
        if (!apart_x and !apart_y) return false;
    }
    return true;
}

// everything place() checks except the elixir: the UI uses it for the red/white ghost
pub fn check(kind: Kind, x: u32, y: u32, team: u8) PlaceResult {
    if (team > 1 or x >= 18 or y >= 32) return .bad_position;
    var in_hand = false;
    for (queue[team][0..4]) |k| {
        if (k == kind) in_hand = true;
    }
    if (!in_hand) return .not_in_hand;
    var stats = unit_defs[@backingInt(kind)].stats;
    // a Mirror is the card that was played last (nothing played yet: it cannot be used)
    if (stats.spell == SP_MIRROR) stats = last_card[team] orelse return .bad_position;
    if (stats.is_spell == 0) {
        if (stats.dig_ticks == 0 and !canDeploy(team, @intCast(x), @intCast(y))) return .enemy_side;
        if (unit_count + stats.count + stats.companion_count > units.len) return .bad_position;
        if (!footprintFree(stats, team, @intCast(x), @intCast(y))) return .bad_position;
    }
    if ((stats.roll > 0 or stats.spell == SP_DELIVERY) and !canDeploy(team, @intCast(x), @intCast(y))) return .enemy_side;
    if (stats.projectile != 0 and projectile_count >= projectiles.len) return .bad_position;
    return .ok;
}

// how many times each evolution card of a team has been played since it was last evolved (see place)
pub var evo_plays: [2][256]u8 = @splat(@splat(0));

// 0 = not an evolution card, otherwise how many plays are still needed before the next one is the evolved one + 1
// (1 = the next play is evolved)
pub fn evoLeft(kind: Kind, team: u8) u8 {
    const st = unit_defs[@backingInt(kind)].stats;
    if (st.evo_of == null) return 0;
    const n = evo_plays[team][@backingInt(kind)];
    return if (n >= st.evo_cycles) 1 else st.evo_cycles - n + 1;
}

pub fn place(kind: Kind, x: u32, y: u32, team: u8) PlaceResult {
    const res = check(kind, x, y, team);
    if (res != .ok) return res;
    var slot: usize = 0;
    for (queue[team][0..4], 0..) |k, i| {
        if (k == kind) slot = i;
    }
    var stats = unit_defs[@backingInt(kind)].stats;
    // a Mirror plays the card that was played last, for 1 elixir more
    const mirrored = stats.spell == SP_MIRROR;
    if (mirrored) stats = last_card[team] orelse return .bad_position;
    // an evolution card comes out as its plain card until it has been played `evo_cycles` times, the next play is the evolved one
    const is_evo_card = !mirrored and stats.evo_of != null;
    const evolved_now = is_evo_card and evo_plays[team][@backingInt(kind)] >= stats.evo_cycles;
    if (is_evo_card and !evolved_now) stats = stats.evo_of.?;
    // a card with a second form (spirit empress): with enough elixir in hand it comes out in that form
    if (!mirrored) {
        if (stats.alt_form) |af| {
            if (elixir[team] >= af.cost) stats = af;
        }
    }
    // where the body ends up: a spell lands on the cell, a unit in the middle of its footprint
    var wx: u32 = x * units_tile + units_tile / 2;
    var wy: u32 = y * units_tile + units_tile / 2;
    if (stats.is_spell == 0) {
        const x0: i32 = @as(i32, @intCast(x)) - @divTrunc(@as(i32, stats.fw) - 1, 2);
        const y0: i32 = @as(i32, @intCast(y)) - @divTrunc(@as(i32, stats.fh) - 1, 2);
        wx = @intCast(@divTrunc((2 * x0 + @as(i32, stats.fw)) * units_tile, 2));
        wy = @intCast(@divTrunc((2 * y0 + @as(i32, stats.fh)) * units_tile, 2));
    }
    const pay: u8 = if (mirrored) stats.cost +| 1 else stats.cost;
    if (elixir[team] < pay) return .no_elixir;
    elixir[team] -= pay;
    if (!mirrored) last_card[team] = stats;
    if (is_evo_card) {
        const ep = &evo_plays[team][@backingInt(kind)];
        ep.* = if (evolved_now) 0 else ep.* + 1;
    }
    if (stats.is_spell == 1) {
        if (stats.projectile == 0) {
            applySpell(stats, wx, wy, team);
        } else {
            const k = towers[if (team == 0) 4 else 5];
            const dx = @as(i64, wx) - @as(i64, k.x);
            const dy = @as(i64, wy) - @as(i64, k.y);
            const d: i64 = @intCast(isqrt(@intCast(dx * dx + dy * dy)));
            const sp: i64 = @divTrunc(@as(i64, stats.projectile) * 4, 3);
            const left: u16 = @intCast(@max(1, @divTrunc(d + sp - 1, sp)));
            const proj_kind: Kind = if (mirrored) kindFromStats(stats) else kind;
            projectiles[projectile_count] = .{ .ox = k.x, .oy = k.y, .tx = wx, .ty = wy, .total = left, .left = left, .team = team, .kind = proj_kind };
            projectile_count += 1;
        }
    } else {
        // a miner digs (dig_ticks) instead of the normal one tick wait after it landed
        const wait: u8 = if (stats.dig_ticks > 0) stats.dig_ticks else if (stats.build_ticks > 0) stats.build_ticks else 1;
        const first_unit = unit_count;
        spawnGroup(stats, stats.count, wx, wy, team, wait, 0);
        defer {
            // general gerry is the last one placed: the skeletons belong to him
            if (stats.evo == EVO_GERRY and unit_count > first_unit + 1) {
                const gid = units[unit_count - 1].id;
                for (units[first_unit .. unit_count - 1]) |*q| q.owner = gid;
            }
        }
        if (stats.companion) |c| {
            if (stats == &goblinstein) {
                // the monster stands beside the doctor, 1 tile towards the middle of the arena
                const side: i64 = if (wx < 14400) 1600 else -1600;
                spawnGroup(c, stats.companion_count, @intCast(@as(i64, wx) + side), wy, team, 1, 0);
            } else {
                const back: i64 = if (team == 0) -1000 else 1000;
                spawnGroup(c, stats.companion_count, wx, wy, team, 1, back);
            }
        }
    }
    const played = queue[team][slot];
    queue[team][slot] = queue[team][4];
    var q: usize = 4;
    while (q < 7) : (q += 1) queue[team][q] = queue[team][q + 1];
    queue[team][7] = played;
    return .ok;
}

pub fn doubleElixir() bool {
    return tick_no + 1200 >= regulation_ticks;
}

pub fn inOvertime() bool {
    return tick_no >= regulation_ticks;
}

pub fn secondsLeft() u64 {
    const end = if (tick_no < regulation_ticks) regulation_ticks else regulation_ticks + overtime_ticks;
    return ((end -| tick_no) + 19) / 20;
}

pub fn step() void {
    stepProjectiles();
    stepBlasts();
    stepZones();
    var ri: usize = 0;
    while (ri < rage_count) {
        rages[ri].left -= 1;
        if (rages[ri].left == 0) {
            rage_count -= 1;
            rages[ri] = rages[rage_count];
        } else {
            ri += 1;
        }
    }
    for (units[0..unit_count]) |*u| tickUnit(u);
    for (0..3) |_| {
        separate();
        pushFromSolids();
    }
    for (units[0..unit_count]) |*u| pushBack(u);
    stepShots();
    stepAxes();
    updateKings();
    towersAttack();
    handleDeaths();
    removeDead();
    collapse();
    var m: u8 = 0;
    for (towers, 0..) |t, i| {
        if (t.hp != 0) m |= @as(u8, 1) << @as(u3, @intCast(i));
    }
    alive_mask = m;
    const need: u8 = if (doubleElixir()) elixir_ticks / 2 else elixir_ticks;
    for (0..2) |t| {
        if (elixir[t] >= elixir_max) {
            elixir_timer[t] = 0;
            continue;
        }
        elixir_timer[t] += 1;
        if (elixir_timer[t] >= need) {
            elixir_timer[t] = 0;
            elixir[t] += 1;
        }
    }
    tick_no += 1;
}

/// 0..1000: how far the next elixir drop of `team` has filled (only for the bar on the phone, the sim does not read it)
pub fn elixirProgress(team: usize) u32 {
    if (elixir[team] >= elixir_max) return 1000;
    const need: u32 = if (doubleElixir()) elixir_ticks / 2 else elixir_ticks;
    if (need == 0) return 1000;
    return @as(u32, elixir_timer[team]) * 1000 / need;
}

pub const Outcome = enum { running, win, lose, draw };

pub fn outcome() Outcome {
    var lost0 = false;
    var lost1 = false;
    var crowns0: u8 = 0;
    var crowns1: u8 = 0;
    var hp0: u64 = 0;
    var hp1: u64 = 0;
    for (&towers) |*t| {
        if (t.hp == 0) {
            if (t.king) {
                if (t.team == 0) lost0 = true else lost1 = true;
            } else if (t.team == 0) {
                crowns1 += 1;
            } else {
                crowns0 += 1;
            }
        } else if (t.team == 0) {
            hp0 += t.hp;
        } else {
            hp1 += t.hp;
        }
    }
    if (lost0) return .lose;
    if (lost1) return .win;
    if (tick_no < regulation_ticks) return .running;
    if (crowns0 != crowns1) return if (crowns0 > crowns1) .win else .lose;
    if (tick_no < regulation_ticks + overtime_ticks) return .running;
    if (hp0 != hp1) return if (hp0 > hp1) .win else .lose;
    return .draw;
}

// ---------------------------------------------------------------- restart support (used by the Android front-end)
var towers0: @TypeOf(towers) = undefined;
var queue0: @TypeOf(queue) = undefined;

pub fn snapshotInitial() void {
    towers0 = towers;
    queue0 = queue;
}

pub fn reset() void {
    towers = towers0;
    queue = queue0;
    unit_count = 0;
    shot_count = 0;
    projectile_count = 0;
    blast_count = 0;
    rage_count = 0;
    zone_count = 0;
    last_card = .{ null, null };
    axe_count = 0;
    tick_no = 0;
    next_id = 1;
    elixir = [2]u8{ 5, 5 };
    elixir_timer = [2]u8{ 0, 0 };
    evo_plays = @splat(@splat(0));
    alive_mask = 0b111111;
}

// ---------------------------------------------------------------- snapshot (rollback netcode, see net.zig)
// everything step() reads or writes. `towers` and `queue` are part of it: both change during a match.
pub const Snapshot = struct {
    units: [max_units]Unit,
    unit_count: usize,
    alive_mask: u8,
    tick_no: u64,
    next_id: u32,
    elixir: [2]u8,
    elixir_timer: [2]u8,
    evo_plays: [2][256]u8,
    towers: @TypeOf(towers),
    queue: @TypeOf(queue),
    shots: [64]Shot,
    shot_count: usize,
    blasts: [16]Blast,
    blast_count: usize,
    rages: [8]Rage,
    rage_count: usize,
    zones: [24]Zone,
    zone_count: usize,
    last_card: [2]?*const UnitStats,
    axes: [16]Axe,
    axe_count: usize,
    projectiles: [16]Projectile,
    projectile_count: usize,
};

pub fn save(snap: *Snapshot) void {
    @memcpy(snap.units[0..unit_count], units[0..unit_count]);
    @memcpy(snap.shots[0..shot_count], shots[0..shot_count]);
    @memcpy(snap.blasts[0..blast_count], blasts[0..blast_count]);
    @memcpy(snap.rages[0..rage_count], rages[0..rage_count]);
    snap.rage_count = rage_count;
    @memcpy(snap.zones[0..zone_count], zones[0..zone_count]);
    snap.zone_count = zone_count;
    snap.last_card = last_card;
    @memcpy(snap.axes[0..axe_count], axes[0..axe_count]);
    snap.axe_count = axe_count;
    @memcpy(snap.projectiles[0..projectile_count], projectiles[0..projectile_count]);
    snap.unit_count = unit_count;
    snap.shot_count = shot_count;
    snap.blast_count = blast_count;
    snap.projectile_count = projectile_count;
    snap.alive_mask = alive_mask;
    snap.tick_no = tick_no;
    snap.next_id = next_id;
    snap.elixir = elixir;
    snap.elixir_timer = elixir_timer;
    snap.evo_plays = evo_plays;
    snap.towers = towers;
    snap.queue = queue;
}

pub fn load(snap: *const Snapshot) void {
    unit_count = snap.unit_count;
    shot_count = snap.shot_count;
    blast_count = snap.blast_count;
    rage_count = snap.rage_count;
    zone_count = snap.zone_count;
    last_card = snap.last_card;
    @memcpy(zones[0..zone_count], snap.zones[0..zone_count]);
    axe_count = snap.axe_count;
    @memcpy(axes[0..axe_count], snap.axes[0..axe_count]);
    projectile_count = snap.projectile_count;
    @memcpy(units[0..unit_count], snap.units[0..unit_count]);
    @memcpy(shots[0..shot_count], snap.shots[0..shot_count]);
    @memcpy(blasts[0..blast_count], snap.blasts[0..blast_count]);
    @memcpy(rages[0..rage_count], snap.rages[0..rage_count]);
    @memcpy(projectiles[0..projectile_count], snap.projectiles[0..projectile_count]);
    alive_mask = snap.alive_mask;
    tick_no = snap.tick_no;
    next_id = snap.next_id;
    elixir = snap.elixir;
    elixir_timer = snap.elixir_timer;
    evo_plays = snap.evo_plays;
    towers = snap.towers;
    queue = snap.queue;
}
