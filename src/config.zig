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
    battleUse: ?struct { recoverHp: u32 } = null,

    pub const Stack = zhu.extend.slot.StackT(Id);
    pub const Product = struct { drop: Stack, health: u8 };

    pub fn get(id: Id) Item {
        return data.get(id);
    }
};

pub const Stats = struct {
    maxHp: i32,
    maxMp: i32,
    attack: i32,
    defense: i32,
    magicAttack: i32,
    magicDefense: i32,
    agility: i32,
    luck: i32,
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
        skill: []const u8,
        rating: i32,
    };

    pub const Visual = struct {
        sprite: []const u8,
        idle: []const u8,
        scale: f32 = 1,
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
