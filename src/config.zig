const std = @import("std");
const zhu = @import("zhu");
const array = zhu.enums.array;

pub const AnimalId = enum(zhu.Hash) {
    cow = zhu.hash("cow"),
    sheep = zhu.hash("sheep"),
};

pub const Action = enum {
    idle, // 待机
    walk, // 行走
    sleep, // 睡眠
    eat, // 进食
    hoe, // 锄地
    watering, // 浇水
    planting, // 播种
    sickle, // 镰刀
    axe, // 斧头
    pickaxe, // 镐头
};

pub const Growth = enum { seed, sprout, growing, mature };

pub const CropId = enum { strawberry, potato };

pub const PointLight = struct {
    radius: f32 = 96,
    offset: zhu.Vector2 = .zero,
    color: zhu.Color = .rgba(255, 184, 87, 255),
    intensity: f32 = 1.0,
};

const AnimationFields = zhu.enums.FieldStruct(Action, ?zhu.Animation);

const Player = struct {
    offset: zhu.Vector2,
    rows: [4]i8,
    animations: AnimationFields,
};

const rawCharacters = @import("zon/config.zon").characters;
pub const CharacterId = std.meta.FieldEnum(@TypeOf(rawCharacters));

pub const Npc = struct {
    name: ?zhu.i18n.Name = null,
    portrait: ?zhu.Image.Name = null,
    offset: zhu.Vector2,
    rows: [4]i8,
    animations: AnimationFields,
    speed: f32,
    wanderRadius: f32,
    soundId: ?zhu.audio.Name = null,
    voice: ?struct { probability: f32, coolDown: f32 } = null,
    dialog: []const zhu.i18n.Name = &.{},
};

pub const Scope = enum { oneEnemy, oneAlly };

pub const Item = struct {
    pub const Id = std.meta.FieldEnum(@TypeOf(@import("zon/item.zon")));
    const data = array.fromFields(Id, Item, @import("zon/item.zon"));

    name: zhu.i18n.Name,
    category: zhu.i18n.Name,
    description: zhu.i18n.Name,
    limit: u32,
    icon: zhu.Image.Name,
    product: ?Stack = null,
    hit: ?Product = null,
    battleUse: ?struct {
        scope: Scope,
        recoverHp: u32,
    } = null,
    equipment: ?Equipment = null,

    pub const Stack = zhu.extend.slot.StackT(Id);
    pub const Product = struct { drop: Stack, health: u8 };

    pub fn get(id: Id) Item {
        return data.get(id);
    }

    pub fn canEquip(item: Id, actorId: Actor.Id, part: Equipment.Part) bool {
        const equip = get(item).equipment orelse return false;
        return equip.part == part and equip.canEquip(actorId);
    }
};

pub const Equipment = struct {
    pub const Part = enum { weapon, head, body, boot, accessory };

    part: Part,
    bonuses: Stats,
    // 两个列表都须满足。null 表示不限，空列表表示无人可穿戴。
    allowedClasses: ?[]const Class.Id = null,
    allowedActors: ?[]const Actor.Id = null,

    pub fn canEquip(self: Equipment, actorId: Actor.Id) bool {
        if (self.allowedClasses) |classes| {
            const class = Actor.get(actorId).class;
            if (std.mem.findScalar(Class.Id, classes, class) == null) return false;
        }
        const actors = self.allowedActors orelse return true;
        return std.mem.findScalar(Actor.Id, actors, actorId) != null;
    }
};

pub const Stats = struct {
    mhp: i32 = 0,
    mmp: i32 = 0,
    atk: i32 = 0,
    def: i32 = 0,
    mat: i32 = 0,
    mdf: i32 = 0,
    agi: i32 = 0,
    luk: i32 = 0,
};

pub const Troop = enum {
    @"troop.slime",
    @"troop.goblin_pair",
    @"troop.gnome_pair",

    pub fn enemy(self: Troop) Enemy {
        return Enemy.get(self.enemyId());
    }

    pub fn enemyId(self: Troop) Enemy.Id {
        return switch (self) {
            .@"troop.slime" => .slime,
            .@"troop.goblin_pair" => .goblin,
            .@"troop.gnome_pair" => .gnome,
        };
    }

    pub fn count(self: Troop) usize {
        return switch (self) {
            .@"troop.slime" => 3,
            .@"troop.goblin_pair", .@"troop.gnome_pair" => 2,
        };
    }
};

pub const Skill = struct {
    pub const Id = std.meta.FieldEnum(@TypeOf(@import("zon/skill.zon")));
    const data = array.fromFields(Id, Skill, @import("zon/skill.zon"));

    name: zhu.i18n.Name,
    mpCost: i32,
    scope: Scope,
    effect: union(enum) {
        physical,
        magical: i32,
        heal,
        none,
    },
    addStatus: ?struct {
        status: Status,
        chancePercent: u8,
    } = null,

    pub const Status = enum { stun, poison };

    pub fn get(id: Id) Skill {
        return data.get(id);
    }
};

pub const Enemy = struct {
    pub const Id = std.meta.FieldEnum(@TypeOf(@import("zon/enemy.zon")));
    const data = array.fromFields(Id, Enemy, @import("zon/enemy.zon"));

    name: zhu.i18n.Name,
    stats: Stats,
    exp: u32,
    gold: u32,
    drops: []const Drop = &.{},
    actions: []const Enemy.Action,
    visual: Visual,

    pub const Drop = struct {
        item: Item.Id,
        chance: f32,
    };

    pub const Action = struct {
        skill: Skill.Id,
        rating: i32,
    };

    pub const Visual = struct {
        sprite: []const u8,
        idle: []const u8,
        shadowOffset: zhu.Vector2 = .zero,
    };

    pub fn get(id: Id) Enemy {
        return data.get(id);
    }
};

pub const CropStage = struct {
    image: zhu.Image.Name,
    offset: zhu.Vector2 = .zero,
    duration: f32,
};

pub const Shop = struct {
    pub const Id = std.meta.FieldEnum(@TypeOf(@import("zon/shop.zon").shops));
    const source: struct {
        shops: zhu.enums.FieldStruct(Id, Shop),
        sell: zhu.enums.FieldStruct(Item.Id, ?u32),
    } = @import("zon/shop.zon");
    const data = array.fromFields(Id, Shop, source.shops);
    const sell = array.fromFields(Item.Id, ?u32, source.sell);

    title: zhu.i18n.Name,
    greeting: zhu.i18n.Name,
    entries: []const Entry,

    pub const Entry = struct {
        item: Item.Id,
        price: u32,
    };

    pub fn get(id: Id) Shop {
        return data.get(id);
    }

    pub fn sellPrice(id: Item.Id) ?u32 {
        return sell.get(id);
    }
};

pub const MapId = enum {
    school,
    town,
    home_exterior,
    home_interior,

    pub fn name(self: MapId) zhu.i18n.Name {
        switch (self) {
            inline else => |id| {
                const key = "map." ++ @tagName(id) ++ ".name";
                return @field(zhu.i18n.Name, key);
            },
        }
    }
};

pub const Quest = struct {
    pub const Id = std.meta.FieldEnum(@TypeOf(@import("zon/quest.zon")));
    const data = array.fromFields(Id, Quest, @import("zon/quest.zon"));

    title: zhu.i18n.Name,
    description: zhu.i18n.Name,
    objective: Objective,
    reward: Reward = .{},
    dialog: Dialog,

    pub const Objective = union(enum) {
        defeat: struct {
            enemy: Enemy.Id,
            count: u32,
            map: MapId,
            position: zhu.Vector2,
            marker: zhu.i18n.Name,
        },
    };

    pub const Reward = struct {
        gold: u32 = 0,
        items: []const Item.Stack = &.{},
    };

    pub const Dialog = struct {
        offer: []const zhu.i18n.Name,
        inProgress: []const zhu.i18n.Name,
        ready: []const zhu.i18n.Name,
        completed: []const zhu.i18n.Name,
    };

    pub fn get(id: Id) Quest {
        return data.get(id);
    }
};

pub const Class = struct {
    pub const Id = std.meta.FieldEnum(@TypeOf(@import("zon/class.zon")));
    const data = array.fromFields(Id, Class, @import("zon/class.zon"));

    pub const Shape = enum { linear, early, late };
    pub const ExpCurve = struct {
        basis: u32 = 30,
        extra: u32 = 20,
        accA: u32 = 30,
        accB: u32 = 30,
    };
    pub const ParamCurve = struct {
        level1: i32,
        level99: i32,
        shape: Shape = .linear,

        pub fn at(self: ParamCurve, level: u16, maxLevel: u16) i32 {
            var raw: f32 = 0;
            if (maxLevel > 1) {
                const clamped = std.math.clamp(level, 1, maxLevel);
                const gained: f32 = @floatFromInt(clamped - 1);
                const span: f32 = @floatFromInt(maxLevel - 1);
                raw = gained / span;
            }
            const t = switch (self.shape) {
                .linear => raw,
                .early => std.math.pow(f32, raw, 0.6),
                .late => std.math.pow(f32, raw, 1.5),
            };
            const start: f32 = @floatFromInt(self.level1);
            const end: f32 = @floatFromInt(self.level99);
            const value = start + (end - start) * t;
            const rounded: i32 = @intFromFloat(@round(value));
            return @max(1, rounded);
        }
    };
    pub const Curves = struct {
        mhp: ParamCurve,
        mmp: ParamCurve,
        atk: ParamCurve,
        def: ParamCurve,
        mat: ParamCurve,
        mdf: ParamCurve,
        agi: ParamCurve,
        luk: ParamCurve,
    };

    name: zhu.i18n.Name,
    expCurve: ExpCurve = .{},
    curves: Curves,

    pub fn get(id: Id) Class {
        return data.get(id);
    }

    pub fn expForLevel(self: Class, level: u16) u32 {
        if (level <= 1) return 0;
        const curve = self.expCurve;
        const accB: f64 = @floatFromInt(@max(1, curve.accB));
        const lvl: f64 = @floatFromInt(level);
        const prev: f64 = @floatFromInt(level - 1);
        const accA: f64 = @floatFromInt(curve.accA);
        const exponent = 0.9 + accA / 250.0;
        const basis: f64 = @floatFromInt(@max(1, curve.basis));
        const extra: f64 = @floatFromInt(curve.extra);
        const denom = 6.0 + lvl * lvl / 50.0 / accB;
        const growth = basis * std.math.pow(f64, prev, exponent);
        const value = growth * lvl * (lvl + 1.0) / denom + prev * extra;
        if (value <= 0) return 0;
        return @intFromFloat(@round(value));
    }
};

pub const Actor = struct {
    pub const Id = std.meta.FieldEnum(@TypeOf(@import("zon/actor.zon")));
    const data = array.fromFields(Id, Actor, @import("zon/actor.zon"));

    pub const Progress = struct {
        level: u16,
        // 满级时保留达到满级的累计经验，用于限制总经验。
        nextLevelExp: u32,

        /// 从当前等级推进，返回截断到满级门槛的累计经验。
        pub fn advance(self: *Progress, actor: Actor, totalExp: u32) u32 {
            while (self.level < actor.maxLevel) {
                if (totalExp < self.nextLevelExp) break;
                self.level += 1;
                if (self.level == actor.maxLevel) break;
                const class = Class.get(actor.class);
                self.nextLevelExp = class.expForLevel(self.level + 1);
            }
            return @min(totalExp, self.nextLevelExp);
        }
    };

    name: zhu.i18n.Name,
    class: Class.Id,
    skills: []const Skill.Id,
    initialLevel: u16 = 1,
    maxLevel: u16 = 99,
    portrait: ?zhu.Image.Name = null,

    pub fn get(id: Id) Actor {
        return data.get(id);
    }

    pub fn statsAt(self: Actor, level: u16) Stats {
        const curves = Class.get(self.class).curves;
        return .{
            .mhp = curves.mhp.at(level, self.maxLevel),
            .mmp = curves.mmp.at(level, self.maxLevel),
            .atk = curves.atk.at(level, self.maxLevel),
            .def = curves.def.at(level, self.maxLevel),
            .mat = curves.mat.at(level, self.maxLevel),
            .mdf = curves.mdf.at(level, self.maxLevel),
            .agi = curves.agi.at(level, self.maxLevel),
            .luk = curves.luk.at(level, self.maxLevel),
        };
    }

    pub fn initialProgress(self: Actor) Progress {
        std.debug.assert(self.initialLevel >= 1);
        std.debug.assert(self.initialLevel <= self.maxLevel);
        const next = @min(self.initialLevel +| 1, self.maxLevel);
        return .{
            .level = self.initialLevel,
            .nextLevelExp = Class.get(self.class).expForLevel(next),
        };
    }
};

const StageFields = zhu.enums.FieldStruct(Growth, CropStage);
const CropStages = std.EnumArray(Growth, CropStage);

const Config = struct {
    player: Player,
    playerLight: PointLight,
    animals: zhu.enums.FieldStruct(AnimalId, Npc),
    characters: zhu.enums.FieldStruct(CharacterId, Npc),
    crops: zhu.enums.FieldStruct(CropId, StageFields),
};

const zon: Config = @import("zon/config.zon");

pub const player = zon.player;
pub const playerLight = zon.playerLight;
pub const animals = zon.animals;
pub const characters = zon.characters;

const crops = blk: {
    var table: std.EnumArray(CropId, CropStages) = .initUndefined();
    for (std.enums.values(CropId)) |kind| {
        const stages = @field(zon.crops, @tagName(kind));
        table.set(kind, array.fromFields(Growth, CropStage, stages));
    }
    break :blk table;
};

pub fn harvestItem(kind: CropId) Item.Id {
    return switch (kind) {
        .strawberry => .strawberry,
        .potato => .potato,
    };
}

pub fn cropStage(kind: CropId, stage: Growth) CropStage {
    return crops.get(kind).get(stage);
}
