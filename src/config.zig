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

pub const ItemId = std.meta.FieldEnum(@TypeOf(@import("zon/item.zon")));

pub const Stack = zhu.extend.slot.StackT(ItemId);

pub const Product = struct { drop: Stack, health: u8 };

pub const PointLight = struct {
    radius: f32 = 96,
    offset: zhu.Vector2 = .zero,
    color: zhu.Color = .rgba(255, 184, 87, 255),
    intensity: f32 = 1.0,
};

const AnimationFields = zhu.enums.FieldStruct(Action, ?zhu.Animation);

pub const Actor = struct {
    offset: zhu.Vector2,
    rows: [4]i8,
    animations: AnimationFields,
};

const rawCharacters = @import("zon/config.zon").characters;
pub const CharacterId = std.meta.FieldEnum(@TypeOf(rawCharacters));

pub const Npc = struct {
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
    name: zhu.i18n.Name,
    category: zhu.i18n.Name,
    description: zhu.i18n.Name,
    limit: u32,
    icon: zhu.Image.Name,
    product: ?Stack = null,
    hit: ?Product = null,
    battleUse: ?struct { recoverHp: u32 } = null,
};

pub const CropStage = struct {
    image: zhu.Image.Name,
    offset: zhu.Vector2 = .zero,
    duration: f32,
};

pub const ShopId = std.meta.FieldEnum(@TypeOf(@import("zon/shop.zon").shops));

pub const ShopEntry = struct {
    item: ItemId,
    price: u32,
};

pub const Shop = struct {
    title: zhu.i18n.Name,
    greeting: zhu.i18n.Name,
    entries: []const ShopEntry,
};

const StageFields = zhu.enums.FieldStruct(Growth, CropStage);
const CropStages = std.EnumArray(Growth, CropStage);

const Config = struct {
    player: Actor,
    playerLight: PointLight,
    animals: zhu.enums.FieldStruct(AnimalId, Npc),
    characters: zhu.enums.FieldStruct(CharacterId, Npc),
    crops: zhu.enums.FieldStruct(CropId, StageFields),
};

const zon: Config = @import("zon/config.zon");
const itemZon: zhu.enums.FieldStruct(ItemId, Item) = @import("zon/item.zon");
const shopZon: struct {
    shops: zhu.enums.FieldStruct(ShopId, Shop),
    sell: zhu.enums.FieldStruct(ItemId, ?u32),
} = @import("zon/shop.zon");

pub const player = zon.player;
pub const playerLight = zon.playerLight;
pub const animals = zon.animals;
pub const characters = zon.characters;

const items = array.fromFields(ItemId, Item, itemZon);
const shops = array.fromFields(ShopId, Shop, shopZon.shops);
const sell = array.fromFields(ItemId, ?u32, shopZon.sell);
const crops = blk: {
    var table: std.EnumArray(CropId, CropStages) = .initUndefined();
    for (std.enums.values(CropId)) |kind| {
        const stages = @field(zon.crops, @tagName(kind));
        table.set(kind, array.fromFields(Growth, CropStage, stages));
    }
    break :blk table;
};

pub fn item(id: ItemId) Item {
    return items.get(id);
}

pub fn sellPrice(id: ItemId) ?u32 {
    return sell.get(id);
}

pub fn harvestItem(kind: CropId) ItemId {
    return switch (kind) {
        .strawberry => .strawberry,
        .potato => .potato,
    };
}

pub fn cropStage(kind: CropId, stage: Growth) CropStage {
    return crops.get(kind).get(stage);
}

pub fn shop(id: ShopId) Shop {
    return shops.get(id);
}
