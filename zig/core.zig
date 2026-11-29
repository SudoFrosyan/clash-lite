const std = @import("std");

pub const deploy_ticks: u8 = 20;
pub const king_warmup_ticks: u8 = 80;
pub const units_tile = 1600;
pub const max_units = 128;
pub const regulation_ticks: u64 = 3 * 60 * 20;
pub const overtime_ticks: u64 = 2 * 60 * 20;
pub const elixir_max: u8 = 10;
pub const elixir_ticks: u8 = 56;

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
    glyph: u8 = '?',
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
    weight: u8 = 1,
    push_power: u8 = 1,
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
    // ticks the card stays a see-through token (untargetable, does nothing) after it is placed
    deploy_time: u8 = deploy_ticks,
};

pub const hog_rider = UnitStats{
    .glyph = 'H',
    .hp = 1697,
    .damage = 317,
    .speed = 120,
    .range = 1280,
    .first_hit_ticks = 12,
    .hit_ticks = 32,
    .cost = 4,
    .can_jump = 1,
    .love_buildings = 1,
    .aggro_radius = 15200,
    .weight = 0,
    .push_power = 1,
};

pub const knight = UnitStats{
    .glyph = 'K',
    .hp = 1766,
    .damage = 202,
    .speed = 60,
    .range = 1200,
    .first_hit_ticks = 10,
    .hit_ticks = 24,
    .cost = 3,
};

pub const giant = UnitStats{
    .glyph = 'G',
    .hp = 3968,
    .damage = 253,
    .speed = 45,
    .range = 1200,
    .first_hit_ticks = 10,
    .hit_ticks = 30,
    .cost = 5,
    .love_buildings = 1,
    .size = 1600, // round body, 2 tiles wide
    .fw = 2, // placement footprint: 2 wide, 1 long
    .fh = 1,
    .aggro_radius = 12000,
    .weight = 2,
    .push_power = 2,
};

pub const mini_pekka = UnitStats{
    .glyph = 'P',
    .hp = 1390,
    .damage = 755,
    .speed = 90,
    .range = 1200,
    .first_hit_ticks = 10,
    .hit_ticks = 32,
    .cost = 4,
};

pub const musketeer = UnitStats{
    .glyph = 'M',
    .hp = 721,
    .damage = 217,
    .speed = 60,
    .range = 9600,
    .first_hit_ticks = 14,
    .hit_ticks = 20,
    .cost = 4,
    .projectile = 1000,
    .attack_air = 1,
    .aggro_radius = 9600,
    .weight = 0,
    .push_power = 0,
};

pub const baby_dragon = UnitStats{
    .glyph = 'D',
    .hp = 1152,
    .damage = 168,
    .speed = 90,
    .range = 5600,
    .first_hit_ticks = 6,
    .hit_ticks = 30,
    .cost = 4,
    .projectile = 1000,
    .attack_air = 1,
    .fly = 1,
    .splash = 2400,
};

pub const goblins = UnitStats{
    .glyph = 'O',
    .hp = 202,
    .damage = 125,
    .speed = 120,
    .range = 800,
    .first_hit_ticks = 12,
    .hit_ticks = 22,
    .cost = 2,
    .size = 400,
    .count = 4,
    .stagger = 4,
    .weight = 0,
    .push_power = 0,
};

pub const skeleton_army = UnitStats{
    .glyph = 'S',
    .hp = 81,
    .damage = 81,
    .speed = 90,
    .range = 800,
    .first_hit_ticks = 10,
    .hit_ticks = 22,
    .cost = 3,
    .size = 350,
    .count = 15,
    .weight = 0,
    .push_power = 0,
};

pub const ice_wizard = UnitStats{
    .glyph = 'I',
    .hp = 688,
    .damage = 89,
    .speed = 60,
    .range = 8800,
    .first_hit_ticks = 10,
    .hit_ticks = 34,
    .cost = 3,
    .projectile = 700,
    .attack_air = 1,
    .splash = 2400,
    .slow = 50,
    .spawn_damage = 84,
    .spawn_radius = 4800,
    .spawn_slow = 20,
    .weight = 0,
    .push_power = 0,
};

pub const cannon = UnitStats{
    .glyph = 'C',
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
    .push_power = 0,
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

pub const giant_snowball = UnitStats{
    .cost = 2,
    .damage = 179,
    .tower_damage = 45,
    .splash = 4000,
    .slow = 60,
    .knockback = 2880,
    .projectile = 800,
    .is_spell = 1,
};

// Common - Archers (level 11)
pub const archers = UnitStats{
    .glyph = 'A',
    .hp = 304,
    .damage = 112,
    .speed = 60,
    .range = 8000,
    .first_hit_ticks = 10,
    .hit_ticks = 18,
    .cost = 3,
    .count = 2,
    .attack_air = 1,
    .projectile = 600,
};

// Common - Barbarians (level 11)
pub const barbarians = UnitStats{
    .glyph = 'B',
    .hp = 716,
    .damage = 192,
    .speed = 60,
    .range = 1120,
    .first_hit_ticks = 8,
    .hit_ticks = 28,
    .cost = 5,
    .count = 5,
};

// Common - Bats (level 11)
pub const bats = UnitStats{
    .glyph = 'T',
    .hp = 81,
    .damage = 81,
    .speed = 120,
    .range = 1920,
    .first_hit_ticks = 12,
    .hit_ticks = 26,
    .cost = 2,
    .count = 5,
    .attack_air = 1,
    .fly = 1,
};

// Common - Berserker (level 11)
pub const berserker = UnitStats{
    .glyph = 'E',
    .hp = 896,
    .damage = 102,
    .speed = 90,
    .range = 1280,
    .first_hit_ticks = 4,
    .hit_ticks = 12,
    .cost = 2,
};

// Common - Bomber (level 11)
pub const bomber = UnitStats{
    .glyph = 'R',
    .hp = 304,
    .damage = 212,
    .speed = 60,
    .range = 7200,
    .first_hit_ticks = 4,
    .hit_ticks = 36,
    .cost = 2,
    .projectile = 400,
    .splash = 2400,
};

// Common - Electro Spirit (level 11)
pub const electro_spirit = UnitStats{
    .glyph = 'L',
    .hp = 215,
    .damage = 99,
    .speed = 120,
    .range = 4000,
    .first_hit_ticks = 10,
    .hit_ticks = 20,
    .cost = 1,
    .attack_air = 1,
    .splash = 4000,
    .stun = 10,
    .suicide = 1,
    .chain = 9,
};

// Common - Elite Barbarians (level 11)
pub const elite_barbarians = UnitStats{
    .glyph = 'N',
    .hp = 1341,
    .damage = 384,
    .speed = 90,
    .range = 1920,
    .first_hit_ticks = 10,
    .hit_ticks = 28,
    .cost = 6,
    .count = 2,
};

// Common - Fire Spirit (level 11)
pub const fire_spirit = UnitStats{
    .glyph = 'F',
    .hp = 215,
    .damage = 207,
    .speed = 120,
    .range = 4000,
    .first_hit_ticks = 10,
    .hit_ticks = 20,
    .cost = 1,
    .attack_air = 1,
    .splash = 3680,
    .suicide = 1,
};

// Common - Firecracker (level 11)
pub const firecracker = UnitStats{
    .glyph = 'J',
    .hp = 304,
    .damage = 64,
    .speed = 90,
    .range = 9600,
    .first_hit_ticks = 13,
    .hit_ticks = 60,
    .cost = 3,
    .aggro_radius = 9600,
    .attack_air = 1,
    .projectile = 550,
    .shrapnel_range = 17600,
    .shrapnel_width = 640,
    .recoil = 800,
};

// Common - Goblin Gang (level 11)
pub const goblin_gang = UnitStats{
    .glyph = 'Q',
    .hp = 202,
    .damage = 120,
    .speed = 120,
    .range = 800,
    .first_hit_ticks = 12,
    .hit_ticks = 22,
    .cost = 3,
    .count = 3,
    .size = 400,
    .weight = 0,
    .push_power = 0,
    .companion = &gang_spear_goblin,
    .companion_count = 3,
};

// Common - Ice Spirit (level 11)
pub const ice_spirit = UnitStats{
    .glyph = 'U',
    .hp = 215,
    .damage = 110,
    .speed = 120,
    .range = 4000,
    .first_hit_ticks = 10,
    .hit_ticks = 20,
    .cost = 1,
    .attack_air = 1,
    .splash = 2400,
    .stun = 22,
    .suicide = 1,
};

// Common - Minion Horde (level 11)
pub const minion_horde = UnitStats{
    .glyph = 'V',
    .hp = 230,
    .damage = 107,
    .speed = 90,
    .range = 4000,
    .first_hit_ticks = 10,
    .hit_ticks = 22,
    .cost = 5,
    .count = 6,
    .attack_air = 1,
    .fly = 1,
    .projectile = 1000,
};

// Common - Minions (level 11)
pub const minions = UnitStats{
    .glyph = 'W',
    .hp = 230,
    .damage = 107,
    .speed = 90,
    .range = 4000,
    .first_hit_ticks = 10,
    .hit_ticks = 24,
    .cost = 3,
    .count = 3,
    .attack_air = 1,
    .fly = 1,
    .projectile = 1000,
};

// Common - Rascals (level 11)
pub const rascals = UnitStats{
    .glyph = 'X',
    .hp = 1868,
    .damage = 217,
    .speed = 60,
    .range = 1280,
    .first_hit_ticks = 8,
    .hit_ticks = 30,
    .cost = 5,
    .companion = &rascal_girl,
    .companion_count = 2,
};

// Common - Royal Giant (level 11)
pub const royal_giant = UnitStats{
    .glyph = 'Y',
    .hp = 3164,
    .damage = 307,
    .speed = 45,
    .range = 8000,
    .first_hit_ticks = 18,
    .hit_ticks = 36,
    .cost = 6,
    .love_buildings = 1,
    .projectile = 1000,
};

// Common - Royal Recruits (level 11)
pub const royal_recruits = UnitStats{
    .glyph = 'Z',
    .hp = 547,
    .damage = 133,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 10,
    .hit_ticks = 26,
    .cost = 7,
    .count = 6,
    .shield = 240,
};

// Common - Skeleton Barrel (level 11)
pub const skeleton_barrel = UnitStats{
    .glyph = 'a',
    .hp = 532,
    .damage = 0,
    .speed = 90,
    .range = 560,
    .first_hit_ticks = 1,
    .hit_ticks = 22,
    .cost = 3,
    .count = 7,
    .fly = 1,
    .love_buildings = 1,
    .death_damage = 145,
    .death_radius = 3200,
    .death_spawn = &skeletons,
    .death_spawn_count = 7,
    .die_on_hit = 1,
};

// Common - Skeleton Dragons (level 11)
pub const skeleton_dragons = UnitStats{
    .glyph = 'b',
    .hp = 560,
    .damage = 161,
    .speed = 90,
    .range = 5600,
    .first_hit_ticks = 8,
    .hit_ticks = 40,
    .cost = 4,
    .count = 2,
    .attack_air = 1,
    .fly = 1,
    .projectile = 500,
    .splash = 2400,
};

// Common - Skeletons (level 11)
pub const skeletons = UnitStats{
    .glyph = 'c',
    .hp = 81,
    .damage = 81,
    .speed = 90,
    .range = 800,
    .first_hit_ticks = 10,
    .hit_ticks = 22,
    .cost = 1,
    .count = 3,
};

// Common - Spear Goblins (level 11)
pub const spear_goblins = UnitStats{
    .glyph = 'd',
    .hp = 133,
    .damage = 81,
    .speed = 120,
    .range = 8000,
    .first_hit_ticks = 10,
    .hit_ticks = 32,
    .cost = 2,
    .count = 3,
    .attack_air = 1,
    .projectile = 500,
};

// Rare - Battle Healer (level 11)
pub const battle_healer = UnitStats{
    .glyph = 'e',
    .hp = 1920,
    .damage = 268,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 6,
    .hit_ticks = 40,
    .cost = 4,
};

// Rare - Battle Ram (level 11)
pub const battle_ram = UnitStats{
    .glyph = 'f',
    .hp = 967,
    .damage = 286,
    .speed = 60,
    .range = 800,
    .first_hit_ticks = 4,
    .hit_ticks = 20,
    .cost = 4,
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
    .glyph = 'g',
    .hp = 261,
    .damage = 156,
    .speed = 120,
    .range = 10400,
    .first_hit_ticks = 7,
    .hit_ticks = 16,
    .cost = 3,
    .aggro_radius = 10400,
    .attack_air = 1,
    .projectile = 800,
};

// Rare - Elixir Golem (level 11)
pub const elixir_golem = UnitStats{
    .glyph = 'h',
    .hp = 1569,
    .damage = 253,
    .speed = 45,
    .range = 1280,
    .first_hit_ticks = 16,
    .hit_ticks = 22,
    .cost = 3,
    .love_buildings = 1,
};

// Rare - Flying Machine (level 11)
pub const flying_machine = UnitStats{
    .glyph = 'i',
    .hp = 614,
    .damage = 171,
    .speed = 90,
    .range = 9600,
    .first_hit_ticks = 10,
    .hit_ticks = 22,
    .cost = 4,
    .aggro_radius = 9600,
    .attack_air = 1,
    .fly = 1,
    .projectile = 800,
};

// Rare - Furnace (level 11)
pub const furnace = UnitStats{
    .glyph = 'j',
    .hp = 727,
    .damage = 179,
    .speed = 60,
    .range = 9600,
    .first_hit_ticks = 10,
    .hit_ticks = 36,
    .cost = 4,
    .aggro_radius = 9600,
    .attack_air = 1,
    .projectile = 700,
    .spawn_unit = &fire_spirit,
    .spawn_every = 140,
};

// Rare - Goblin Demolisher (level 11)
pub const goblin_demolisher = UnitStats{
    .glyph = 'k',
    .hp = 1300,
    .damage = 186,
    .speed = 60,
    .range = 8000,
    .first_hit_ticks = 10,
    .hit_ticks = 24,
    .cost = 4,
    .projectile = 400,
    .splash = 2400,
};

// Rare - Heal Spirit (level 11)
pub const heal_spirit = UnitStats{
    .glyph = 'l',
    .hp = 215,
    .damage = 110,
    .speed = 120,
    .range = 4000,
    .first_hit_ticks = 10,
    .hit_ticks = 20,
    .cost = 1,
    .attack_air = 1,
    .splash = 2400,
    .suicide = 1,
    .heal = 400,
    .heal_radius = 4000,
};

// Rare - Ice Golem (level 11)
pub const ice_golem = UnitStats{
    .glyph = 'm',
    .hp = 1315,
    .damage = 92,
    .speed = 45,
    .range = 1200,
    .first_hit_ticks = 20,
    .hit_ticks = 50,
    .cost = 2,
    .love_buildings = 1,
};

// Rare - Mega Minion (level 11)
pub const mega_minion = UnitStats{
    .glyph = 'n',
    .hp = 837,
    .damage = 312,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 8,
    .hit_ticks = 30,
    .cost = 3,
    .attack_air = 1,
    .fly = 1,
    .projectile = 1000,
};

// Rare - Minion Giant (level 11)
pub const minion_giant = UnitStats{
    .glyph = 'o',
    .hp = 1817,
    .damage = 168,
    .speed = 60,
    .range = 6400,
    .first_hit_ticks = 10,
    .hit_ticks = 34,
    .cost = 4,
    .size = 600,
    .fly = 1,
    .love_buildings = 1,
    .weight = 2,
    .push_power = 2,
    .projectile = 600,
};

// Rare - Royal Hogs (level 11)
pub const royal_hogs = UnitStats{
    .glyph = 'p',
    .hp = 837,
    .damage = 74,
    .speed = 120,
    .range = 1120,
    .first_hit_ticks = 8,
    .hit_ticks = 24,
    .cost = 5,
    .count = 4,
    .aggro_radius = 15200,
    .love_buildings = 1,
    .can_jump = 1,
    .weight = 0,
    .push_power = 1,
};

// Rare - Suspicious Bush (level 11)
pub const suspicious_bush = UnitStats{
    .glyph = 'q',
    .hp = 81,
    .damage = 0,
    .speed = 60,
    .range = 800,
    .first_hit_ticks = 1,
    .hit_ticks = 28,
    .cost = 2,
    .size = 400,
    .love_buildings = 1,
    .death_spawn = &bush_goblin,
    .death_spawn_count = 2,
    .stealth = 1,
    .die_on_hit = 1,
};

// Rare - Three Musketeers (level 11)
pub const three_musketeers = UnitStats{
    .glyph = 'r',
    .hp = 883,
    .damage = 204,
    .speed = 60,
    .range = 9600,
    .first_hit_ticks = 14,
    .hit_ticks = 26,
    .cost = 9,
    .count = 3,
    .aggro_radius = 9600,
    .attack_air = 1,
    .weight = 0,
    .push_power = 0,
    .projectile = 1000,
};

// Rare - Valkyrie (level 11)
pub const valkyrie = UnitStats{
    .glyph = 's',
    .hp = 1907,
    .damage = 266,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 2,
    .hit_ticks = 30,
    .cost = 4,
    .splash = 3200,
};

// Rare - Wizard (level 11)
pub const wizard = UnitStats{
    .glyph = 't',
    .hp = 832,
    .damage = 281,
    .speed = 60,
    .range = 8800,
    .first_hit_ticks = 8,
    .hit_ticks = 28,
    .cost = 5,
    .attack_air = 1,
    .projectile = 600,
    .splash = 2400,
};

// Rare - Zappies (level 11)
pub const zappies = UnitStats{
    .glyph = 'u',
    .hp = 529,
    .damage = 117,
    .speed = 60,
    .range = 7200,
    .first_hit_ticks = 16,
    .hit_ticks = 44,
    .cost = 4,
    .count = 3,
    .attack_air = 1,
    .stun = 10,
};

// Epic - Balloon (level 11)
pub const balloon = UnitStats{
    .glyph = 'v',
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
    .death_radius = 4800,
    .death_delay = 60,
};

// Epic - Bowler (level 11)
pub const bowler = UnitStats{
    .glyph = 'w',
    .hp = 2081,
    .damage = 289,
    .speed = 45,
    .range = 6400,
    .first_hit_ticks = 10,
    .hit_ticks = 50,
    .cost = 5,
    .projectile = 170,
};

// Epic - Cannon Cart (level 11)
pub const cannon_cart = UnitStats{
    .glyph = 'x',
    .hp = 1809,
    .damage = 212,
    .speed = 60,
    .range = 8800,
    .first_hit_ticks = 10,
    .hit_ticks = 18,
    .cost = 5,
    .projectile = 1000,
};

// Epic - Dark Prince (level 11)
pub const dark_prince = UnitStats{
    .glyph = 'y',
    .hp = 1200,
    .damage = 266,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 12,
    .hit_ticks = 28,
    .cost = 4,
    .splash = 1760,
    .shield = 256,
    .charge_range = 4800,
    .charge_speed = 120,
    .charge_damage = 532,
};

// Epic - Electro Dragon (level 11)
pub const electro_dragon = UnitStats{
    .glyph = 'z',
    .hp = 1049,
    .damage = 192,
    .speed = 60,
    .range = 5600,
    .first_hit_ticks = 16,
    .hit_ticks = 46,
    .cost = 5,
    .attack_air = 1,
    .fly = 1,
    .stun = 10,
};

// Epic - Electro Giant (level 11)
pub const electro_giant = UnitStats{
    .glyph = '0',
    .hp = 3952,
    .damage = 163,
    .speed = 45,
    .range = 1920,
    .first_hit_ticks = 20,
    .hit_ticks = 36,
    .cost = 7,
    .love_buildings = 1,
    .stun = 10,
};

// Epic - Executioner (level 11)
pub const executioner = UnitStats{
    .glyph = '1',
    .hp = 1280,
    .damage = 168,
    .speed = 60,
    .range = 7200,
    .first_hit_ticks = 10,
    .hit_ticks = 18,
    .cost = 5,
    .attack_air = 1,
    .projectile = 550,
};

// Epic - Giant Skeleton (level 11)
pub const giant_skeleton = UnitStats{
    .glyph = '2',
    .hp = 3361,
    .damage = 276,
    .speed = 60,
    .range = 1280,
    .first_hit_ticks = 6,
    .hit_ticks = 26,
    .cost = 6,
};

// Epic - Goblin Giant (level 11)
pub const goblin_giant = UnitStats{
    .glyph = '3',
    .hp = 3022,
    .damage = 176,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 16,
    .hit_ticks = 30,
    .cost = 6,
    .love_buildings = 1,
    .projectile = 500,
};

// Epic - Golem (level 11)
pub const golem = UnitStats{
    .glyph = '4',
    .hp = 5120,
    .damage = 312,
    .speed = 45,
    .range = 1200,
    .first_hit_ticks = 20,
    .hit_ticks = 50,
    .cost = 8,
    .love_buildings = 1,
};

// Epic - Guards (level 11)
pub const guards = UnitStats{
    .glyph = '5',
    .hp = 81,
    .damage = 117,
    .speed = 90,
    .range = 2560,
    .first_hit_ticks = 10,
    .hit_ticks = 20,
    .cost = 3,
    .count = 3,
    .shield = 256,
};

// Epic - Hunter (level 11)
pub const hunter = UnitStats{
    .glyph = '6',
    .hp = 885,
    .damage = 84,
    .speed = 60,
    .range = 6400,
    .first_hit_ticks = 14,
    .hit_ticks = 44,
    .cost = 4,
    .attack_air = 1,
    .projectile = 550,
};

// Epic - P.E.K.K.A. (level 11)
pub const pekka = UnitStats{
    .glyph = '7',
    .hp = 3760,
    .damage = 842,
    .speed = 45,
    .range = 1920,
    .first_hit_ticks = 10,
    .hit_ticks = 36,
    .cost = 7,
};

// Epic - Prince (level 11)
pub const prince = UnitStats{
    .glyph = '8',
    .hp = 1920,
    .damage = 391,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 10,
    .hit_ticks = 28,
    .cost = 5,
};

// Epic - Rune Giant (level 11)
pub const rune_giant = UnitStats{
    .glyph = '9',
    .hp = 2662,
    .damage = 120,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 10,
    .hit_ticks = 30,
    .cost = 4,
};

// Epic - Wall Breakers (level 11)
pub const wall_breakers = UnitStats{
    .glyph = '@',
    .hp = 330,
    .damage = 302,
    .speed = 120,
    .range = 800,
    .first_hit_ticks = 10,
    .hit_ticks = 20,
    .cost = 2,
    .count = 2,
    .love_buildings = 1,
    .splash = 2400,
};

// Epic - Witch (level 11)
pub const witch = UnitStats{
    .glyph = '#',
    .hp = 839,
    .damage = 135,
    .speed = 60,
    .range = 8800,
    .first_hit_ticks = 14,
    .hit_ticks = 22,
    .cost = 5,
    .attack_air = 1,
    .projectile = 600,
    .splash = 2400,
};

// Legendary - Bandit (level 11)
pub const bandit = UnitStats{
    .glyph = '%',
    .hp = 906,
    .damage = 194,
    .speed = 90,
    .range = 1200,
    .first_hit_ticks = 8,
    .hit_ticks = 20,
    .cost = 3,
};

// Legendary - Electro Wizard (level 11)
pub const electro_wizard = UnitStats{
    .glyph = '&',
    .hp = 714,
    .damage = 115,
    .speed = 90,
    .range = 8000,
    .first_hit_ticks = 12,
    .hit_ticks = 36,
    .cost = 4,
    .attack_air = 1,
    .stun = 10,
};

// Legendary - Fisherman (level 11)
pub const fisherman = UnitStats{
    .glyph = '*',
    .hp = 870,
    .damage = 194,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 2,
    .hit_ticks = 26,
    .cost = 3,
};

// Legendary - Goblin Machine (level 11)
pub const goblin_machine = UnitStats{
    .glyph = '+',
    .hp = 2150,
    .damage = 212,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 10,
    .hit_ticks = 24,
    .cost = 5,
    .projectile = 250,
};

// Legendary - Inferno Dragon (level 11)
pub const inferno_dragon = UnitStats{
    .glyph = '=',
    .hp = 1295,
    .damage = 35,
    .speed = 60,
    .range = 5600,
    .first_hit_ticks = 8,
    .hit_ticks = 8,
    .cost = 4,
    .attack_air = 1,
    .fly = 1,
    .ramp_dmg2 = 120,
    .ramp_dmg3 = 422,
};

// Legendary - Lava Hound (level 11)
pub const lava_hound = UnitStats{
    .glyph = '!',
    .hp = 3581,
    .damage = 53,
    .speed = 45,
    .range = 5600,
    .first_hit_ticks = 20,
    .hit_ticks = 26,
    .cost = 7,
    .size = 600,
    .fly = 1,
    .love_buildings = 1,
    .weight = 2,
    .push_power = 2,
    .projectile = 400,
    .death_spawn = &lava_pup,
    .death_spawn_count = 6,
};

// Legendary - Lumberjack (level 11)
pub const lumberjack = UnitStats{
    .glyph = '~',
    .hp = 1282,
    .damage = 256,
    .speed = 120,
    .range = 1120,
    .first_hit_ticks = 8,
    .hit_ticks = 16,
    .cost = 4,
};

// Legendary - Magic Archer (level 11)
pub const magic_archer = UnitStats{
    .glyph = '^',
    .hp = 529,
    .damage = 133,
    .speed = 60,
    .range = 11200,
    .first_hit_ticks = 14,
    .hit_ticks = 22,
    .cost = 4,
    .aggro_radius = 11200,
    .attack_air = 1,
    .projectile = 1000,
};

// Legendary - Mega Knight (level 11)
pub const mega_knight = UnitStats{
    .glyph = ':',
    .hp = 3993,
    .damage = 268,
    .speed = 60,
    .range = 1920,
    .first_hit_ticks = 10,
    .hit_ticks = 34,
    .cost = 7,
    .splash = 2080,
};

// Legendary - Miner (level 11)
pub const miner = UnitStats{
    .glyph = ';',
    .hp = 1210,
    .damage = 194,
    .speed = 90,
    .range = 1920,
    .first_hit_ticks = 10,
    .hit_ticks = 26,
    .cost = 3,
};

// Legendary - Mother Witch (level 11)
pub const mother_witch = UnitStats{
    .glyph = '<',
    .hp = 529,
    .damage = 133,
    .speed = 60,
    .range = 8800,
    .first_hit_ticks = 6,
    .hit_ticks = 20,
    .cost = 4,
    .attack_air = 1,
    .projectile = 600,
};

// Legendary - Night Witch (level 11)
pub const night_witch = UnitStats{
    .glyph = '>',
    .hp = 906,
    .damage = 314,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 15,
    .hit_ticks = 26,
    .cost = 4,
};

// Legendary - Phoenix (level 11)
pub const phoenix = UnitStats{
    .glyph = '$',
    .hp = 1052,
    .damage = 217,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 10,
    .hit_ticks = 20,
    .cost = 4,
    .attack_air = 1,
    .fly = 1,
};

// Legendary - Princess (level 11)
pub const princess_stats = UnitStats{
    .glyph = '/',
    .hp = 261,
    .damage = 168,
    .speed = 60,
    .range = 14400,
    .first_hit_ticks = 6,
    .hit_ticks = 60,
    .cost = 3,
    .aggro_radius = 14400,
    .attack_air = 1,
    .projectile = 600,
    .splash = 3200,
};

// Legendary - Ram Rider (level 11)
pub const ram_rider = UnitStats{
    .glyph = '|',
    .hp = 1766,
    .damage = 271,
    .speed = 60,
    .range = 1280,
    .first_hit_ticks = 12,
    .hit_ticks = 36,
    .cost = 5,
    .love_buildings = 1,
};

// Legendary - Royal Ghost (level 11)
pub const royal_ghost = UnitStats{
    .glyph = '-',
    .hp = 1210,
    .damage = 261,
    .speed = 90,
    .range = 1920,
    .first_hit_ticks = 12,
    .hit_ticks = 36,
    .cost = 3,
};

// Legendary - Sparky (level 11)
pub const sparky = UnitStats{
    .glyph = '_',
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
};

// helper unit (not a card): lava_pup
pub const lava_pup = UnitStats{
    .glyph = '.',
    .hp = 217,
    .damage = 81,
    .speed = 60,
    .range = 2560,
    .first_hit_ticks = 20,
    .hit_ticks = 34,
    .cost = 0,
    .attack_air = 1,
    .fly = 1,
    .projectile = 500,
};

// helper unit (not a card): bush_goblin
pub const bush_goblin = UnitStats{
    .glyph = ',',
    .hp = 304,
    .damage = 256,
    .speed = 60,
    .range = 1280,
    .first_hit_ticks = 10,
    .hit_ticks = 28,
    .cost = 0,
    .size = 400,
};

// helper unit (not a card): ram_barbarian
pub const ram_barbarian = UnitStats{
    .glyph = '(',
    .hp = 716,
    .damage = 192,
    .speed = 60,
    .range = 1120,
    .first_hit_ticks = 8,
    .hit_ticks = 26,
    .cost = 0,
};

// helper unit (not a card): rascal_girl
pub const rascal_girl = UnitStats{
    .glyph = ')',
    .hp = 261,
    .damage = 125,
    .speed = 60,
    .range = 8000,
    .first_hit_ticks = 10,
    .hit_ticks = 20,
    .cost = 0,
    .attack_air = 1,
    .projectile = 800,
};

// helper unit (not a card): gang_spear_goblin
pub const gang_spear_goblin = UnitStats{
    .glyph = '[',
    .hp = 133,
    .damage = 81,
    .speed = 120,
    .range = 8000,
    .first_hit_ticks = 10,
    .hit_ticks = 34,
    .cost = 0,
    .size = 400,
    .attack_air = 1,
    .weight = 0,
    .push_power = 0,
    .projectile = 500,
};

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
    giant_snowball = 0x09,
    cannon = 0x0A,
    ice_wizard = 0x0B,
    archers = 0x0C,
    barbarians = 0x0D,
    bats = 0x0E,
    berserker = 0x0F,
    bomber = 0x10,
    electro_spirit = 0x11,
    elite_barbarians = 0x12,
    fire_spirit = 0x13,
    firecracker = 0x14,
    goblin_gang = 0x15,
    ice_spirit = 0x16,
    minion_horde = 0x17,
    minions = 0x18,
    rascals = 0x19,
    royal_giant = 0x1A,
    royal_recruits = 0x1B,
    skeleton_barrel = 0x1C,
    skeleton_dragons = 0x1D,
    skeletons = 0x1E,
    spear_goblins = 0x1F,
    battle_healer = 0x20,
    battle_ram = 0x21,
    dart_goblin = 0x22,
    elixir_golem = 0x23,
    flying_machine = 0x24,
    furnace = 0x25,
    goblin_demolisher = 0x26,
    heal_spirit = 0x27,
    ice_golem = 0x28,
    mega_minion = 0x29,
    minion_giant = 0x2A,
    royal_hogs = 0x2B,
    suspicious_bush = 0x2C,
    three_musketeers = 0x2D,
    valkyrie = 0x2E,
    wizard = 0x2F,
    zappies = 0x30,
    balloon = 0x31,
    bowler = 0x32,
    cannon_cart = 0x33,
    dark_prince = 0x34,
    electro_dragon = 0x35,
    electro_giant = 0x36,
    executioner = 0x37,
    giant_skeleton = 0x38,
    goblin_giant = 0x39,
    golem = 0x3A,
    guards = 0x3B,
    hunter = 0x3C,
    pekka = 0x3D,
    prince = 0x3E,
    rune_giant = 0x3F,
    wall_breakers = 0x40,
    witch = 0x41,
    bandit = 0x42,
    electro_wizard = 0x43,
    fisherman = 0x44,
    goblin_machine = 0x45,
    inferno_dragon = 0x46,
    lava_hound = 0x47,
    lumberjack = 0x48,
    magic_archer = 0x49,
    mega_knight = 0x4A,
    miner = 0x4B,
    mother_witch = 0x4C,
    night_witch = 0x4D,
    phoenix = 0x4E,
    princess = 0x4F,
    ram_rider = 0x50,
    royal_ghost = 0x51,
    sparky = 0x52,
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
    .{ .name = "giant_snowball", .alias = "gs", .stats = &giant_snowball },
    .{ .name = "cannon", .alias = "c", .stats = &cannon },
    .{ .name = "ice_wizard", .alias = "iw", .stats = &ice_wizard },
    .{ .name = "archers", .alias = "a", .stats = &archers },
    .{ .name = "barbarians", .alias = "b", .stats = &barbarians },
    .{ .name = "bats", .alias = "ba", .stats = &bats },
    .{ .name = "berserker", .alias = "be", .stats = &berserker },
    .{ .name = "bomber", .alias = "bo", .stats = &bomber },
    .{ .name = "electro_spirit", .alias = "es", .stats = &electro_spirit },
    .{ .name = "elite_barbarians", .alias = "eb", .stats = &elite_barbarians },
    .{ .name = "fire_spirit", .alias = "fs", .stats = &fire_spirit },
    .{ .name = "firecracker", .alias = "f", .stats = &firecracker },
    .{ .name = "goblin_gang", .alias = "gg", .stats = &goblin_gang },
    .{ .name = "ice_spirit", .alias = "is", .stats = &ice_spirit },
    .{ .name = "minion_horde", .alias = "mh", .stats = &minion_horde },
    .{ .name = "minions", .alias = "mi", .stats = &minions },
    .{ .name = "rascals", .alias = "r", .stats = &rascals },
    .{ .name = "royal_giant", .alias = "rg", .stats = &royal_giant },
    .{ .name = "royal_recruits", .alias = "rr", .stats = &royal_recruits },
    .{ .name = "skeleton_barrel", .alias = "sb", .stats = &skeleton_barrel },
    .{ .name = "skeleton_dragons", .alias = "sd", .stats = &skeleton_dragons },
    .{ .name = "skeletons", .alias = "s", .stats = &skeletons },
    .{ .name = "spear_goblins", .alias = "sg", .stats = &spear_goblins },
    .{ .name = "battle_healer", .alias = "bh", .stats = &battle_healer },
    .{ .name = "battle_ram", .alias = "br", .stats = &battle_ram },
    .{ .name = "dart_goblin", .alias = "dg", .stats = &dart_goblin },
    .{ .name = "elixir_golem", .alias = "eg", .stats = &elixir_golem },
    .{ .name = "flying_machine", .alias = "fm", .stats = &flying_machine },
    .{ .name = "furnace", .alias = "fu", .stats = &furnace },
    .{ .name = "goblin_demolisher", .alias = "gd", .stats = &goblin_demolisher },
    .{ .name = "heal_spirit", .alias = "hs", .stats = &heal_spirit },
    .{ .name = "ice_golem", .alias = "ig", .stats = &ice_golem },
    .{ .name = "mega_minion", .alias = "mm", .stats = &mega_minion },
    .{ .name = "minion_giant", .alias = "mg", .stats = &minion_giant },
    .{ .name = "royal_hogs", .alias = "rh", .stats = &royal_hogs },
    .{ .name = "suspicious_bush", .alias = "su", .stats = &suspicious_bush },
    .{ .name = "three_musketeers", .alias = "tm", .stats = &three_musketeers },
    .{ .name = "valkyrie", .alias = "v", .stats = &valkyrie },
    .{ .name = "wizard", .alias = "w", .stats = &wizard },
    .{ .name = "zappies", .alias = "za", .stats = &zappies },
    .{ .name = "balloon", .alias = "bal", .stats = &balloon },
    .{ .name = "bowler", .alias = "bow", .stats = &bowler },
    .{ .name = "cannon_cart", .alias = "cc", .stats = &cannon_cart },
    .{ .name = "dark_prince", .alias = "dp", .stats = &dark_prince },
    .{ .name = "electro_dragon", .alias = "ed", .stats = &electro_dragon },
    .{ .name = "electro_giant", .alias = "el", .stats = &electro_giant },
    .{ .name = "executioner", .alias = "e", .stats = &executioner },
    .{ .name = "giant_skeleton", .alias = "gi", .stats = &giant_skeleton },
    .{ .name = "goblin_giant", .alias = "go", .stats = &goblin_giant },
    .{ .name = "golem", .alias = "gol", .stats = &golem },
    .{ .name = "guards", .alias = "gu", .stats = &guards },
    .{ .name = "hunter", .alias = "hu", .stats = &hunter },
    .{ .name = "pekka", .alias = "p", .stats = &pekka },
    .{ .name = "prince", .alias = "pr", .stats = &prince },
    .{ .name = "rune_giant", .alias = "ru", .stats = &rune_giant },
    .{ .name = "wall_breakers", .alias = "wb", .stats = &wall_breakers },
    .{ .name = "witch", .alias = "wi", .stats = &witch },
    .{ .name = "bandit", .alias = "ban", .stats = &bandit },
    .{ .name = "electro_wizard", .alias = "ew", .stats = &electro_wizard },
    .{ .name = "fisherman", .alias = "fi", .stats = &fisherman },
    .{ .name = "goblin_machine", .alias = "gm", .stats = &goblin_machine },
    .{ .name = "inferno_dragon", .alias = "id", .stats = &inferno_dragon },
    .{ .name = "lava_hound", .alias = "lh", .stats = &lava_hound },
    .{ .name = "lumberjack", .alias = "l", .stats = &lumberjack },
    .{ .name = "magic_archer", .alias = "ma", .stats = &magic_archer },
    .{ .name = "mega_knight", .alias = "mk", .stats = &mega_knight },
    .{ .name = "miner", .alias = "min", .stats = &miner },
    .{ .name = "mother_witch", .alias = "mw", .stats = &mother_witch },
    .{ .name = "night_witch", .alias = "nw", .stats = &night_witch },
    .{ .name = "phoenix", .alias = "ph", .stats = &phoenix },
    .{ .name = "princess", .alias = "pri", .stats = &princess_stats },
    .{ .name = "ram_rider", .alias = "ra", .stats = &ram_rider },
    .{ .name = "royal_ghost", .alias = "ro", .stats = &royal_ghost },
    .{ .name = "sparky", .alias = "sp", .stats = &sparky },
};

pub var queue = [2][8]Kind{
    .{ .hog_rider, .knight, .musketeer, .goblins, .skeleton_army, .cannon, .zap, .ice_wizard },
    .{ .giant, .mini_pekka, .baby_dragon, .knight, .goblins, .skeleton_army, .giant_snowball, .cannon },
};

pub fn findDef(name: []const u8) ?Kind {
    for (unit_defs, 0..) |d, i| {
        if (std.mem.eql(u8, d.name, name) or std.mem.eql(u8, d.alias, name)) {
            const k: Kind = @enumFromInt(i);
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
    fly_dx: i32,
    fly_dy: i32,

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
            .deploy = stats.deploy_time,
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
            .spawn_cd = stats.spawn_every,
            .charge_dist = 0,
            .ramp_ticks = 0,
            .ramp_key = 0,
            .reset_cd = false,
            .fly_dx = 0,
            .fly_dy = 0,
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

fn bit(m: u8, i: u3) u8 {
    return (m >> i) & 1;
}

fn flipV(m: u8) u8 {
    return (bit(m, 2) << 0) | (bit(m, 3) << 1) | (bit(m, 0) << 2) | (bit(m, 1) << 3) | (bit(m, 5) << 4) | (bit(m, 4) << 5);
}

fn flipH(m: u8) u8 {
    return (bit(m, 1) << 0) | (bit(m, 0) << 1) | (bit(m, 3) << 2) | (bit(m, 2) << 3) | (bit(m, 4) << 4) | (bit(m, 5) << 5);
}

const Dist = [32][18]u16;

const dirs8 = [_][2]i32{
    .{ 1, 0 },  .{ -1, 0 }, .{ 0, 1 },  .{ 0, -1 },
    .{ 1, 1 },  .{ 1, -1 }, .{ -1, 1 }, .{ -1, -1 },
};

fn laneOk(c: Cell, x: usize, lo: usize, hi: usize) bool {
    return switch (c) {
        .empty, .bridge => true,
        .river => x >= lo and x < hi,
        .tower, .nothing => false,
    };
}

fn cellOk(r: usize, c: usize, mask: u8, lo: usize, hi: usize) bool {
    const t = tower_at[r][c];
    if (t >= 0) return !bitSet(mask, @intCast(t));
    return laneOk(field[r][c], c, lo, hi);
}

fn edgeOk(mask: u8, y: usize, x: usize, dy: i32, dx: i32, lo: usize, hi: usize) ?[2]usize {
    const ny = @as(i32, @intCast(y)) + dy;
    const nx = @as(i32, @intCast(x)) + dx;
    if (ny < 0 or ny >= 32 or nx < 0 or nx >= 18) return null;
    const uy: usize = @intCast(ny);
    const ux: usize = @intCast(nx);
    if (!cellOk(uy, ux, mask, lo, hi)) return null;
    if (dy != 0 and dx != 0) {
        if (!cellOk(y, ux, mask, lo, hi)) return null;
        if (!cellOk(uy, x, mask, lo, hi)) return null;
    }
    return .{ uy, ux };
}

fn stepCost(nb: [2]usize, d: [2]i32, lo: usize, hi: usize) u16 {
    _ = nb;
    _ = lo;
    _ = hi;
    return if (d[0] != 0 and d[1] != 0) 14 else 10;
}

fn buildDist(mask: u8, lo: usize, hi: usize) Dist {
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
            if (ti >= 0 and bitSet(enemy_bits, @intCast(ti)) and bitSet(mask, @intCast(ti))) {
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
            const nd = dist[cy][cx] + stepCost(nb, d, lo, hi);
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

const tables_lane: [64]Dist = blk: {
    @setEvalBranchQuota(2_000_000_000);
    var t: [64]Dist = undefined;
    for (0..64) |m| {
        t[m] = buildDist(@intCast(m), 2, 5);
    }
    break :blk t;
};

const tables_jump: [64]Dist = blk: {
    @setEvalBranchQuota(2_000_000_000);
    var t: [64]Dist = undefined;
    for (0..64) |m| {
        t[m] = buildDist(@intCast(m), 0, 18);
    }
    break :blk t;
};

fn nextStep(table: *const Dist, mask: u8, y: usize, x: usize, lo: usize, hi: usize) [2]usize {
    const here = table[y][x];
    if (here == std.math.maxInt(u16)) return .{ y, x };

    var best: [2]usize = .{ y, x };
    var best_total: u32 = std.math.maxInt(u32);
    for (dirs8) |d| {
        const nb = edgeOk(mask, y, x, d[0], d[1], lo, hi) orelse continue;
        const v = table[nb[0]][nb[1]];
        if (v == std.math.maxInt(u16)) continue;
        const total: u32 = @as(u32, v) + stepCost(.{ y, x }, d, lo, hi);
        if (total < best_total) {
            best_total = total;
            best = nb;
        }
    }
    return best;
}

fn cellCenterX(col: usize) u32 {
    return @intCast(col * units_tile + units_tile / 2);
}

fn cellCenterY(row: usize) u32 {
    return @intCast((31 - row) * units_tile + units_tile / 2);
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
    const s: i64 = curSpeed(u);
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

fn princess(x: u32, y: u32, team: u8) Tower {
    return .{
        .x = x,
        .y = y,
        .team = team,
        .hp = 3052,
        .max_hp = 3052,
        .half = 2400,
        .range = 12000,
        .period = 16,
        .cooldown = 0,
        .king = false,
        .shot_speed = 600,
        .active = true,
        .warmup = 0,
    };
}

fn kingTower(x: u32, y: u32, team: u8) Tower {
    return .{
        .x = x,
        .y = y,
        .team = team,
        .hp = 4824,
        .max_hp = 4824,
        .half = 3200,
        .range = 11200,
        .period = 20,
        .cooldown = 0,
        .king = true,
        .shot_speed = 1000,
        .active = false,
        .warmup = king_warmup_ticks,
    };
}

pub var towers = [_]Tower{
    princess(5600, 40800, 1),
    princess(23200, 40800, 1),
    princess(5600, 10400, 0),
    princess(23200, 10400, 0),
    kingTower(14400, 4800, 0),
    kingTower(14400, 46400, 1),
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

// freeze / slow every enemy tower (king included) whose body is within r of the point
fn statusTowers(cx: i64, cy: i64, team: u8, r: i64, stun: u8, slow: u8) void {
    if (stun == 0 and slow == 0) return;
    for (&towers) |*t| {
        if (t.hp == 0 or t.team == team) continue;
        if (distSqToTower(@intCast(cx), @intCast(cy), t) > r * r) continue;
        if (stun > t.stun) t.stun = stun;
        if (slow > t.slow) t.slow = slow;
    }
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
            continue;
        }
        for (units[0..unit_count]) |*u| {
            if (u.hp == 0 or !targetable(u)) continue;
            if (t.team == u.team) continue;
            const reach: i64 = t.range - t.half + @as(i64, u.stats.size);
            if (distSqToTower(u.x, u.y, t) <= reach * reach) {
                if (!fireShot(t.x, t.y, t.team, null, tower_damage, t.shot_speed, u, null)) dealDamage(u, tower_damage);
                t.cooldown = t.period - 1;
                break;
            }
        }
    }
}

const Target = union(enum) { none, tower: *Tower, unit: *Unit };

const reach_tol: i64 = 400;

fn canHit(a: *const UnitStats, b: *const UnitStats) bool {
    if (b.fly == 1 and a.attack_air == 0) return false;
    if (a.love_buildings == 1 and b.is_building == 0) return false;
    return true;
}

fn distSqUnits(a: *const Unit, b: *const Unit) i64 {
    const dx = @as(i64, a.x) - @as(i64, b.x);
    const dy = @as(i64, a.y) - @as(i64, b.y);
    return dx * dx + dy * dy;
}

// buildings are rounded rectangles: footprint in tiles, corners rounded by box_corner
const box_corner: i64 = 480;

fn boxHalfX(s: *const UnitStats) i64 {
    return @as(i64, s.fw) * (units_tile / 2);
}

fn boxHalfY(s: *const UnitStats) i64 {
    return @as(i64, s.fh) * (units_tile / 2);
}

// big round walking bodies reach from their edge, not from the centre: the range stays what it
// was for a normal 500-sized unit, the extra body radius is added on top
fn bigExtra(s: *const UnitStats) i64 {
    if (s.is_building == 1 or s.size <= 800) return 0;
    return @as(i64, s.size) - 500;
}

// squared distance from a point to the rectangle centred on (cx, cy) with half extents hx, hy
fn distSqToBox(x: i64, y: i64, cx: i64, cy: i64, hx: i64, hy: i64) i64 {
    const px = std.math.clamp(x, cx - hx, cx + hx);
    const py = std.math.clamp(y, cy - hy, cy + hy);
    const dx = x - px;
    const dy = y - py;
    return dx * dx + dy * dy;
}

fn pickTarget(u: *Unit) Target {
    var best: Target = .none;
    var best_d2: i64 = std.math.maxInt(i64);
    const r: i64 = @as(i64, u.stats.range) + bigExtra(u.stats);
    for (&towers) |*t| {
        if (t.hp == 0 or t.team == u.team) continue;
        const d2 = distSqToTower(u.x, u.y, t);
        if (d2 <= r * r and d2 < best_d2) {
            best = .{ .tower = t };
            best_d2 = d2;
        }
    }
    for (units[0..unit_count]) |*o| {
        if (o == u or o.hp == 0 or o.team == u.team or !targetable(o)) continue;
        if (!canHit(u.stats, o.stats)) continue;
        if (o.stats.is_building == 1) {
            // rounded rectangle: measure to its surface
            const cr = @min(box_corner, @min(boxHalfX(o.stats), boxHalfY(o.stats)));
            const d2 = distSqToBox(u.x, u.y, o.x, o.y, boxHalfX(o.stats) - cr, boxHalfY(o.stats) - cr);
            const rb: i64 = r + cr;
            if (d2 <= rb * rb and d2 < best_d2) {
                best = .{ .unit = o };
                best_d2 = d2;
            }
            continue;
        }
        const d2 = distSqUnits(u, o);
        const rr: i64 = r + @as(i64, o.stats.size);
        if (d2 <= rr * rr and d2 < best_d2) {
            best = .{ .unit = o };
            best_d2 = d2;
        }
    }
    return best;
}

fn findAggro(u: *Unit) ?*Unit {
    var best: ?*Unit = null;
    var best_d2: i64 = std.math.maxInt(i64);
    const a: i64 = u.stats.aggro_radius;
    for (units[0..unit_count]) |*o| {
        if (o == u or o.hp == 0 or o.team == u.team or !targetable(o)) continue;
        if (!canHit(u.stats, o.stats)) continue;
        const d2 = distSqUnits(u, o);
        if (d2 <= a * a and d2 < best_d2) {
            best = o;
            best_d2 = d2;
        }
    }
    return best;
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
        if (a.knock > 0 and o.stats.is_building == 0 and o.stats.weight <= 1) {
            var d: i64 = @intCast(isqrt(@intCast(d2)));
            if (d == 0) {
                dx = 0;
                dy = if (team == 0) 1 else -1;
                d = 1;
            }
            const sx = @divTrunc(dx * 400, d);
            const sy = @divTrunc(dy * 400, d);
            var k: i64 = 0;
            while (k < @divTrunc(a.knock, 400)) : (k += 1) nudge(o, sx, sy);
            o.state = .walk;
            o.has_tgt = false;
        }
    }
}

fn hitUnit(src: ?*const UnitStats, team: u8, dmg: u16, o: *Unit) void {
    if (src) |s| {
        if (s.splash > 0) {
            areaEffect(@intCast(o.x), @intCast(o.y), team, .{ .r = s.splash, .dmg = dmg, .slow = s.slow }, s);
            return;
        }
        if (s.slow > o.slow_ticks) o.slow_ticks = s.slow;
    }
    dealDamage(o, dmg);
}

pub const Shot = struct { ox: i64, oy: i64, x: i64, y: i64, tx: i64, ty: i64, speed: i64, team: u8, src: ?*const UnitStats, dmg: u16, unit_id: u32, tower: ?*Tower };

pub var shots: [64]Shot = undefined;
pub var shot_count: usize = 0;

fn fireShot(ox: u32, oy: u32, team: u8, src: ?*const UnitStats, dmg: u16, tpm: u16, tu: ?*Unit, tt: ?*Tower) bool {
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
    shots[shot_count] = .{ .ox = ox, .oy = oy, .x = ox, .y = oy, .tx = tx, .ty = ty, .speed = @divTrunc(@as(i64, tpm) * 4, 3), .team = team, .src = src, .dmg = dmg, .unit_id = id, .tower = tt };
    shot_count += 1;
    return true;
}

fn attackTower(u: *Unit, t: *Tower) void {
    const dmg = effDamage(u);
    if (!(u.stats.projectile > 0 and fireShot(u.x, u.y, u.team, u.stats, dmg, u.stats.projectile, null, t))) {
        t.hp -|= @as(u32, dmg);
        if (u.stats.slow > t.slow) t.slow = u.stats.slow;
    }
    afterAttack(u, @as(i64, t.x), @as(i64, t.y));
}

fn attackUnit(u: *Unit, o: *Unit) void {
    const dmg = effDamage(u);
    if (!(u.stats.projectile > 0 and fireShot(u.x, u.y, u.team, u.stats, dmg, u.stats.projectile, o, null))) {
        hitUnit(u.stats, u.team, dmg, o);
    }
    afterAttack(u, @as(i64, o.x), @as(i64, o.y));
}

fn afterAttack(u: *Unit, tx: i64, ty: i64) void {
    u.charge_dist = 0;
    if (u.stats.recoil > 0) {
        const dx = @as(i64, u.x) - tx;
        const dy = @as(i64, u.y) - ty;
        const d: i64 = @intCast(isqrt(@intCast(dx * dx + dy * dy)));
        if (d > 0) {
            const r: i64 = u.stats.recoil;
            nudge(u, @divTrunc(dx * r, d), @divTrunc(dy * r, d));
        }
    }
    if (u.stats.die_on_hit == 1) u.hp = 0;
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
            if (target) |o| {
                hitUnit(sh.src, sh.team, sh.dmg, o);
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

// true if every point of the straight line from the unit to (tx, ty) is walkable for it
fn lineClear(u: *const Unit, tx: u32, ty: u32) bool {
    const x0: i64 = u.x;
    const y0: i64 = u.y;
    const dx: i64 = @as(i64, tx) - x0;
    const dy: i64 = @as(i64, ty) - y0;
    const d: i64 = @intCast(isqrt(@intCast(dx * dx + dy * dy)));
    const n: i64 = @divTrunc(d, 320) + 1;
    var i: i64 = 1;
    while (i <= n) : (i += 1) {
        if (!walkable(u, x0 + @divTrunc(dx * i, n), y0 + @divTrunc(dy * i, n))) return false;
    }
    return true;
}

fn overRiver(u: *const Unit) bool {
    const col: usize = u.x / units_tile;
    const row: usize = 31 - u.y / units_tile;
    if (col >= 18 or row >= 32) return false;
    return field[row][col] == .river;
}


// ---------------------------------------------------------------- new mechanics

fn targetable(o: *const Unit) bool {
    return o.state != .invulnerable and o.state != .invisible;
}

fn restState(u: *const Unit) State {
    return if (u.stats.stealth == 1) .invisible else .walk;
}

// every hit on a unit goes through here: invulnerable units take nothing,
// the shield absorbs damage first and the excess is lost (never reaches hp)
fn dealDamage(o: *Unit, dmg: u16) void {
    if (o.state == .invulnerable) return;
    if (o.shield > 0) {
        o.shield -|= dmg;
        return;
    }
    o.hp -|= dmg;
}

fn curSpeed(u: *const Unit) i64 {
    var s: i64 = u.stats.speed;
    if (u.stats.charge_range > 0 and u.charge_dist >= u.stats.charge_range) s = u.stats.charge_speed;
    if (u.slow_ticks > 0) s = @divTrunc(s * 7, 10);
    return s;
}

fn effDamage(u: *const Unit) u16 {
    const s = u.stats;
    if (s.ramp_dmg2 > 0 and s.ramp_stage_ticks > 0) {
        const stage = u.ramp_ticks / @as(u16, s.ramp_stage_ticks);
        if (stage == 0) return s.damage;
        if (stage == 1) return s.ramp_dmg2;
        return s.ramp_dmg3;
    }
    if (s.charge_range > 0 and u.charge_dist >= s.charge_range) return s.charge_damage;
    return s.damage;
}

fn trackRamp(u: *Unit, key: usize) void {
    if (u.stats.ramp_dmg2 == 0) return;
    if (u.ramp_key != key) {
        u.ramp_key = key;
        u.ramp_ticks = 0;
    } else {
        u.ramp_ticks +|= 1;
    }
}

// ghost: a placed card - during its deploy time it is a see-through token nobody can hit or aggro on
fn spawnGroup(stats: *const UnitStats, count: u8, wx: u32, wy: u32, team: u8, deploy: u8, dy: i64, ghost: bool) void {
    const probe = Unit.init(stats, wx, wy, team);
    var i: u8 = 0;
    while (i < count and unit_count < units.len) : (i += 1) {
        const o = spawnOffset(count, i);
        var ux: i64 = @as(i64, wx) + o[0];
        var uy: i64 = @as(i64, wy) + o[1] + dy;
        if (!walkable(&probe, ux, uy)) {
            ux = wx;
            uy = wy;
        }
        units[unit_count] = Unit.init(stats, @intCast(ux), @intCast(uy), team);
        units[unit_count].deploy = deploy +| stats.stagger * i;
        if (ghost and units[unit_count].deploy > 0) units[unit_count].state = .invulnerable;
        units[unit_count].id = next_id;
        next_id += 1;
        unit_count += 1;
    }
}

fn blastAt(x: i64, y: i64, team: u8, dmg: u16, r: i64) void {
    areaEffect(x, y, team, .{ .r = r, .dmg = dmg }, null);
    for (&towers) |*t| {
        if (t.hp == 0 or t.team == team) continue;
        if (distSqToTower(@intCast(x), @intCast(y), t) <= r * r) t.hp -|= dmg;
    }
}

const Blast = struct { x: i64, y: i64, team: u8, dmg: u16, r: i64, left: u8 };
var blasts: [16]Blast = undefined;
var blast_count: usize = 0;

fn stepBlasts() void {
    var i: usize = 0;
    while (i < blast_count) {
        blasts[i].left -= 1;
        if (blasts[i].left == 0) {
            const b = blasts[i];
            blastAt(b.x, b.y, b.team, b.dmg, b.r);
            blast_count -= 1;
            blasts[i] = blasts[blast_count];
        } else {
            i += 1;
        }
    }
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
            if (s.death_damage > 0) {
                if (s.death_delay > 0 and blast_count < blasts.len) {
                    blasts[blast_count] = .{ .x = u.x, .y = u.y, .team = u.team, .dmg = s.death_damage, .r = s.death_radius, .left = s.death_delay };
                    blast_count += 1;
                } else {
                    blastAt(u.x, u.y, u.team, s.death_damage, s.death_radius);
                }
            }
            if (s.death_spawn) |ds| spawnGroup(ds, s.death_spawn_count, u.x, u.y, u.team, 10, 0, false);
        }
    }
}

const jump_ticks: u8 = 4;

fn startJump(u: *Unit, tx: u32, ty: u32) void {
    u.state = .invulnerable;
    u.jump_left = jump_ticks;
    u.jx = tx;
    u.jy = ty;
}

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
            if (distSqToTower(u.x, u.y, t) <= tr * tr) t.hp -|= s.damage;
        }
        statusTowers(x, y, u.team, tr, s.stun, s.slow);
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
        if (along >= len - sz and along <= range and cross <= width + sz) dealDamage(o, sh.dmg);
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

fn swing(u: *Unit) bool {
    if (u.state != .attack) {
        u.state = .attack;
        u.atk_cd = if (u.reset_cd) u.stats.hit_ticks else u.stats.first_hit_ticks;
        u.reset_cd = false;
    }
    if (u.atk_cd > 0) {
        if (u.slow_ticks == 0 or tick_no % 10 < 7) u.atk_cd -= 1;
        return false;
    }
    u.atk_cd = u.stats.hit_ticks;
    return true;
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

fn resist(w: u8) i64 {
    return switch (w) {
        0 => 1,
        1 => 3,
        else => 9,
    };
}

fn separate() void {
    for (0..unit_count) |i| {
        for (i + 1..unit_count) |j| {
            const a = &units[i];
            const b = &units[j];
            if (a.hp == 0 or b.hp == 0) continue;
            if (a.stats.fly != b.stats.fly) continue;
            const a_bld = a.stats.is_building == 1;
            const b_bld = b.stats.is_building == 1;
            if (a_bld or b_bld) continue; // buildings: see pushFromSolids
            var am = !a_bld and (b_bld or b.stats.push_power >= a.stats.weight);
            var bm = !b_bld and (a_bld or a.stats.push_power >= b.stats.weight);
            if (!am and !bm) {
                am = !a_bld;
                bm = !b_bld;
            }
            const min_d: i64 = @as(i64, a.stats.size) + @as(i64, b.stats.size);
            const dx = @as(i64, b.x) - @as(i64, a.x);
            const dy = @as(i64, b.y) - @as(i64, a.y);
            const d2 = dx * dx + dy * dy;
            if (d2 >= min_d * min_d) continue;
            const adx = if (dx < 0) -dx else dx;
            const ady = if (dy < 0) -dy else dy;
            var px: i64 = 0;
            var py: i64 = 0;
            if (adx >= ady) {
                px = (min_d - adx) * (if (dx < 0) @as(i64, -1) else 1);
            } else {
                py = (min_d - ady) * (if (dy < 0) @as(i64, -1) else 1);
            }
            if (am and bm) {
                const ra = resist(a.stats.weight);
                const rb = resist(b.stats.weight);
                const hx = @divTrunc(px * rb, ra + rb);
                const hy = @divTrunc(py * rb, ra + rb);
                nudge(a, -hx, -hy);
                nudge(b, px - hx, py - hy);
            } else if (am) {
                nudge(a, -px, -py);
            } else {
                nudge(b, px, py);
            }
        }
    }
}

fn tickUnit(u: *Unit) void {
    const ldx: i64 = @as(i64, u.x) - @as(i64, u.prev_x); // how it moved last tick
    const ldy: i64 = @as(i64, u.y) - @as(i64, u.prev_y);
    u.prev_x = u.x;
    u.prev_y = u.y;
    if (u.hp == 0) return;

    if (u.deploy > 0) {
        const ghost = u.state == .invulnerable;
        u.deploy -= 1;
        u.state = if (ghost and u.deploy > 0) .invulnerable else restState(u);
        if (u.deploy == 0 and u.stats.spawn_damage > 0) {
            areaEffect(@intCast(u.x), @intCast(u.y), u.team, .{ .r = u.stats.spawn_radius, .dmg = u.stats.spawn_damage, .slow = u.stats.spawn_slow }, u.stats);
            statusTowers(u.x, u.y, u.team, u.stats.spawn_radius, 0, u.stats.spawn_slow);
        }
        return;
    }

    // spirit mid-jump: invulnerable until it lands and explodes
    if (u.state == .invulnerable) {
        if (u.jump_left > 1) {
            const n: i64 = u.jump_left;
            u.x = @intCast(@as(i64, u.x) + @divTrunc(@as(i64, u.jx) - @as(i64, u.x), n));
            u.y = @intCast(@as(i64, u.y) + @divTrunc(@as(i64, u.jy) - @as(i64, u.y), n));
            u.jump_left -= 1;
        } else {
            explode(u);
        }
        return;
    }

    // a jumping unit above the river cannot turn or attack until it has landed on the far bank
    if (u.stats.can_jump == 1 and overRiver(u)) {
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
        if (u.stats.reset_on_stun == 1) u.reset_cd = true;
        return;
    }

    if (u.stats.spawn_unit) |su| {
        if (u.spawn_cd > 0) {
            u.spawn_cd -= 1;
        } else {
            spawnGroup(su, 1, u.x, u.y, u.team, 10, 0, false);
            u.spawn_cd = u.stats.spawn_every;
        }
    }

    switch (pickTarget(u)) {
        .none => {},
        .tower => |t| {
            if (u.stats.suicide == 1) {
                startJump(u, u.x, u.y);
                return;
            }
            trackRamp(u, @intFromPtr(t));
            if (swing(u)) attackTower(u, t);
            return;
        },
        .unit => |o| {
            if (u.stats.suicide == 1) {
                startJump(u, o.x, o.y);
                return;
            }
            trackRamp(u, o.id);
            if (swing(u)) attackUnit(u, o);
            return;
        },
    }
    u.ramp_ticks = 0;
    u.state = restState(u);
    if (u.stats.is_building == 1) return;

    if (findAggro(u)) |o| {
        const ox = u.x;
        const oy = u.y;
        moveToward(u, o.x, o.y);
        if (walkable(u, @as(i64, u.x), @as(i64, u.y))) {
            u.has_tgt = false;
            return;
        }
        u.x = ox;
        u.y = oy;
    }

    const col: usize = u.x / units_tile;
    const row: usize = 31 - u.y / units_tile;

    const flip_v = u.team == 1;
    const flip_h = col >= 9;
    var mask = alive_mask;
    if (flip_v) mask = flipV(mask);
    if (flip_h) mask = flipH(mask);
    var cy = if (flip_v) 31 - row else row;
    var cx = if (flip_h) 17 - col else col;

    const on_lane = cx >= 2 and cx < 5;
    const river_near = cy >= 13 and cy <= 18;
    const jump = (u.stats.can_jump == 1 or u.stats.fly == 1) and river_near and !on_lane;
    const table = if (jump) &tables_jump[mask] else &tables_lane[mask];
    const lo: usize = if (jump) 0 else 2;
    const hi: usize = if (jump) 18 else 5;

    // the 8-direction grid path gives the way; the unit does not have to visit every cell centre,
    // it walks to the farthest of the next look_steps cells that it can reach in a straight line
    var target_x: u32 = cellCenterX(col);
    var target_y: u32 = cellCenterY(row);
    var k: usize = 0;
    while (k < look_steps) : (k += 1) {
        const nx = nextStep(table, mask, cy, cx, lo, hi);
        if (nx[0] == cy and nx[1] == cx) break;
        cy = nx[0];
        cx = nx[1];
        const wr = if (flip_v) 31 - cy else cy;
        const wc = if (flip_h) 17 - cx else cx;
        const px = cellCenterX(wc);
        const py = cellCenterY(wr);
        if (k > 0 and !lineClear(u, px, py)) break;
        target_x = px;
        target_y = py;
    }
    u.has_tgt = false;
    moveToward(u, target_x, target_y);
}

// how far a walking body keeps away from a tower wall. Never more than the unit can still
// attack across, so a unit pushed out of the wall can always keep hitting the tower.
fn towerClear(s: *const UnitStats) i64 {
    const reach: i64 = @as(i64, s.range) + bigExtra(s) - 200;
    return @max(0, @min(@as(i64, s.size), reach));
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
        const rc = towerClear(u.stats);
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

pub const Projectile = struct { ox: u32, oy: u32, tx: u32, ty: u32, total: u16, left: u16, team: u8, kind: Kind };

pub var projectiles: [16]Projectile = undefined;
pub var projectile_count: usize = 0;

fn applySpell(stats: *const UnitStats, wx: u32, wy: u32, team: u8) void {
    areaEffect(wx, wy, team, .{ .r = stats.splash, .dmg = stats.damage, .stun = stats.stun, .slow = stats.slow, .knock = stats.knockback }, null);
    const r: i64 = stats.splash;
    for (&towers) |*t| {
        if (t.hp == 0 or t.team == team) continue;
        if (distSqToTower(wx, wy, t) <= r * r) t.hp -|= stats.tower_damage;
    }
    statusTowers(wx, wy, team, r, stats.stun, stats.slow);
}

fn stepProjectiles() void {
    var i: usize = 0;
    while (i < projectile_count) {
        const p = projectiles[i];
        projectiles[i].left -= 1;
        if (projectiles[i].left == 0) {
            applySpell(unit_defs[@intFromEnum(p.kind)].stats, p.tx, p.ty, p.team);
            projectile_count -= 1;
            projectiles[i] = projectiles[projectile_count];
        } else {
            i += 1;
        }
    }
}

pub const PlaceResult = enum { ok, bad_position, enemy_side, no_elixir, not_in_hand };

fn handSlot(team: u8, kind: Kind) ?usize {
    for (queue[team][0..4], 0..) |k, i| {
        if (k == kind) return i;
    }
    return null;
}

fn spawnOffset(count: u8, i: u8) [2]i64 {
    if (count == 1) return .{ 0, 0 };
    const cols: i64 = if (count == 4) 2 else 4;
    const sp: i64 = if (count == 4) 700 else 600;
    const n: i64 = count;
    const k: i64 = i;
    const rows = @divTrunc(n + cols - 1, cols);
    return .{
        @mod(k, cols) * sp - @divTrunc((cols - 1) * sp, 2),
        @divTrunc(k, cols) * sp - @divTrunc((rows - 1) * sp, 2),
    };
}

// the last row of the enemy princess tower: when that tower is down, the pocket on its side
// is open for deploying all the way up to here (like in Clash Royale)
const team0_pocket_max_y: i32 = 26;
const team1_pocket_min_y: i32 = 5;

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

// footprint of a card dropped on cell (x, y): fw x fh tiles, an even size grows to the right / up
fn footX0(st: *const UnitStats, x: i32) i32 {
    return x - @divTrunc(@as(i32, st.fw) - 1, 2);
}

fn footY0(st: *const UnitStats, y: i32) i32 {
    return y - @divTrunc(@as(i32, st.fh) - 1, 2);
}

// the whole body has to fit: every tile of the footprint must be in the deploy zone and walkable
// (no river, no tower, no map edge), and it must not overlap another building
fn footprintFree(stats: *const UnitStats, team: u8, x: i32, y: i32) bool {
    const x0 = footX0(stats, x);
    const y0 = footY0(stats, y);
    const probe = Unit.init(stats, 0, 0, team);
    var gy: i32 = y0;
    while (gy < y0 + @as(i32, stats.fh)) : (gy += 1) {
        var gx: i32 = x0;
        while (gx < x0 + @as(i32, stats.fw)) : (gx += 1) {
            if (!canDeploy(team, gx, gy)) return false;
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

// world position where the body of the card ends up (centre of its footprint)
fn footCenterX(st: *const UnitStats, x: u32) u32 {
    const x0 = footX0(st, @intCast(x));
    return @intCast(@divTrunc((2 * x0 + @as(i32, st.fw)) * units_tile, 2));
}

fn footCenterY(st: *const UnitStats, y: u32) u32 {
    const y0 = footY0(st, @intCast(y));
    return @intCast(@divTrunc((2 * y0 + @as(i32, st.fh)) * units_tile, 2));
}

// everything place() checks except the elixir: the UI uses it for the red/white ghost
pub fn check(kind: Kind, x: u32, y: u32, team: u8) PlaceResult {
    if (team > 1 or x >= 18 or y >= 32) return .bad_position;
    if (handSlot(team, kind) == null) return .not_in_hand;
    const stats = unit_defs[@intFromEnum(kind)].stats;
    if (stats.is_spell == 0) {
        if (!canDeploy(team, @intCast(x), @intCast(y))) return .enemy_side;
        if (unit_count + stats.count + stats.companion_count > units.len) return .bad_position;
        if (!footprintFree(stats, team, @intCast(x), @intCast(y))) return .bad_position;
    }
    if (stats.projectile != 0 and projectile_count >= projectiles.len) return .bad_position;
    return .ok;
}

pub fn place(kind: Kind, x: u32, y: u32, team: u8) PlaceResult {
    const res = check(kind, x, y, team);
    if (res != .ok) return res;
    const slot = handSlot(team, kind) orelse return .not_in_hand;
    const stats = unit_defs[@intFromEnum(kind)].stats;
    const wx: u32 = if (stats.is_spell == 1) x * units_tile + units_tile / 2 else footCenterX(stats, x);
    const wy: u32 = if (stats.is_spell == 1) y * units_tile + units_tile / 2 else footCenterY(stats, y);
    if (elixir[team] < stats.cost) return .no_elixir;
    elixir[team] -= stats.cost;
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
            projectiles[projectile_count] = .{ .ox = k.x, .oy = k.y, .tx = wx, .ty = wy, .total = left, .left = left, .team = team, .kind = kind };
            projectile_count += 1;
        }
    } else {
        spawnGroup(stats, stats.count, wx, wy, team, stats.deploy_time, 0, true);
        if (stats.companion) |c| {
            const back: i64 = if (team == 0) -1000 else 1000;
            spawnGroup(c, stats.companion_count, wx, wy, team, c.deploy_time, back, true);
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
    for (units[0..unit_count]) |*u| tickUnit(u);
    for (0..3) |_| {
        separate();
        pushFromSolids();
    }
    for (units[0..unit_count]) |*u| pushBack(u);
    stepShots();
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
    tick_no = 0;
    next_id = 1;
    elixir = [2]u8{ 5, 5 };
    elixir_timer = [2]u8{ 0, 0 };
    alive_mask = 0b111111;
}
