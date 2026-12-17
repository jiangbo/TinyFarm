const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("component.zig");

const actor = component.actor;
const farm = component.farm;
const item = component.item;
const light = component.light;
const motion = component.motion;
const render = component.render;
const sound = component.sound;
const ui = component.ui;

const World = ecs.World;
const Entity = ecs.Entity;

const AnimationFields = zhu.enums.FieldStruct(actor.Action, ?zhu.Animation);

pub const Actor = struct {
    offset: zhu.Vector2,
    rows: [4]i8,
    animations: AnimationFields,
};

pub const CharacterId = enum { lyria, josh };

const NpcConfig = struct {
    offset: zhu.Vector2,
    rows: [4]i8,
    animations: AnimationFields,
    speed: f32,
    wanderRadius: f32,
    soundId: ?sound.Id = null,
    voice: ?sound.Voice = null,
    dialog: []const []const u8 = &.{},
};

pub const Item = struct {
    name: []const u8,
    category: []const u8,
    description: []const u8,
    limit: u32,
    icon: zhu.Image.Name,
    product: ?item.Stack = null,
    hit: ?item.Product = null,
};

pub const CropStage = struct {
    image: zhu.Image.Name,
    offset: zhu.Vector2 = .zero,
    duration: f32,
};

const StageFields = zhu.enums.FieldStruct(farm.GrowthEnum, CropStage);
const CropStages = std.EnumArray(farm.GrowthEnum, CropStage);

pub const Config = struct {
    player: Actor,
    playerLight: light.Point,
    items: zhu.enums.FieldStruct(item.ItemEnum, Item),
    animals: zhu.enums.FieldStruct(actor.AnimalEnum, NpcConfig),
    characters: zhu.enums.FieldStruct(CharacterId, NpcConfig),
    crops: zhu.enums.FieldStruct(farm.CropEnum, StageFields),
};

const zon: Config = @import("zon/factory.zon");
const items: std.EnumArray(item.ItemEnum, Item) = .init(zon.items);
const crops = blk: {
    var table: std.EnumArray(farm.CropEnum, CropStages) = .initUndefined();
    for (std.enums.values(farm.CropEnum)) |kind| {
        table.set(kind, .init(@field(zon.crops, @tagName(kind))));
    }
    break :blk table;
};

pub fn itemConfig(itemType: item.ItemEnum) Item {
    return items.get(itemType);
}

// 从 CropEnum 得到对应的种子 ItemEnum
pub fn seedItem(kind: farm.CropEnum) item.ItemEnum {
    return switch (kind) {
        .strawberry => .strawberry_seed,
        .potato => .potato_seed,
    };
}

// 从 CropEnum 得到对应的产出 ItemEnum
pub fn harvestItem(kind: farm.CropEnum) item.ItemEnum {
    return switch (kind) {
        .strawberry => .strawberry,
        .potato => .potato,
    };
}

pub fn cropStage(kind: farm.CropEnum, stage: farm.GrowthEnum) CropStage {
    return crops.get(kind).get(stage);
}

pub fn advanceCropOneDay(crop: *farm.Crop, watered: bool) bool {
    if (crop.stage == .mature) return false;

    crop.next -= if (watered) 2 else 1;
    if (crop.next > 0) return false;

    crop.stage = zhu.enums.next(crop.stage);
    crop.next = cropStage(crop.kind, crop.stage).duration;
    return true;
}

fn addActor(world: *World, id: Entity, role: actor.Actor, offset: zhu.Vector2) void {
    const clip = role.animations.getAssertContains(role.action);
    const animator = clip.animator();
    const row = role.frameRow();
    world.add(id, role);
    world.add(id, actor.Pose{ .action = role.action, .row = row });
    world.add(id, animator);
    world.add(id, render.Sprite{
        .image = animator.imageRow(row),
        .offset = offset,
        .flip = role.flip(),
    });
}

pub fn spawnPlayer(world: *World, spawn: zhu.Vector2, facing: actor.Facing) void {
    if (world.getIdentity(actor.Player)) |oldPlayer| {
        world.destroyEntity(oldPlayer);
        world.removeIdentity(actor.Player);
    }

    const player = world.createIdentity(actor.Player);
    world.add(player, spawn);
    world.add(player, motion.Velocity{});
    world.add(player, motion.Shape{
        .circle = .init(.xy(0, -5), 5),
    });
    world.add(player, motion.Blocking{});
    const character: actor.Actor = .{
        .facing = facing,
        .rows = zon.player.rows,
        .animations = comptime &actor.Animations.init(zon.player.animations),
    };
    addActor(world, player, character, zon.player.offset);
    world.add(player, render.Render{ .layer = .actor });
    world.add(player, render.YSort{});
    world.add(player, ui.Target{});
    world.add(player, zon.playerLight);
}

pub fn spawnAnimal(world: *World, kind: actor.Animal) Entity {
    const entity = switch (kind) {
        inline else => |tag| spawnNpc(world, @field(zon.animals, @tagName(tag))),
    };
    world.add(entity, kind);
    const interval = actor.Life.eatInterval;
    world.add(entity, actor.Life{
        .timer = zhu.random.float(interval * 0.5, interval),
    });
    return entity;
}

pub fn spawnCharacter(world: *World, id: CharacterId) Entity {
    const entity = switch (id) {
        inline else => |tag| blk: {
            const config = @field(zon.characters, @tagName(tag));
            break :blk spawnNpc(world, config);
        },
    };
    world.add(entity, id);
    return entity;
}

fn spawnNpc(world: *World, comptime config: NpcConfig) Entity {
    const entity = world.createEntity();
    world.add(entity, motion.Velocity{});
    world.add(entity, motion.Shape{
        .circle = .init(.xy(0, -5), 5),
    });
    world.add(entity, motion.Blocking{});
    const character: actor.Actor = .{
        .rows = config.rows,
        .animations = comptime &actor.Animations.init(config.animations),
    };
    addActor(world, entity, character, config.offset);
    world.add(entity, render.Render{ .layer = .actor });
    world.add(entity, render.YSort{});
    world.add(entity, actor.Npc{});
    world.add(entity, actor.Wander{
        .radius = config.wanderRadius,
        .speed = config.speed,
    });
    if (config.soundId) |id| world.add(entity, id);
    if (config.voice) |voice| world.add(entity, voice);
    if (config.dialog.len != 0) {
        world.add(entity, actor.Interact{});
        world.add(entity, actor.Dialog{ .lines = config.dialog });
    }

    return entity;
}

pub fn spawnCrop(world: *World, position: zhu.Vector2, crop: farm.Crop) Entity {
    const sprite, const layer = cropAppearance(crop);
    const entity = world.createEntity();
    world.add(entity, crop);
    world.add(entity, position);
    world.add(entity, sprite);
    world.add(entity, render.Render{ .layer = layer });
    world.add(entity, render.YSort{});
    return entity;
}

pub fn refreshCropSprite(world: *const World, entity: Entity, crop: farm.Crop) void {
    const sprite, const layer = cropAppearance(crop);
    world.getPtr(entity, render.Sprite).?.* = sprite;
    world.getPtr(entity, render.Render).?.layer = layer;
}

fn cropAppearance(crop: farm.Crop) struct { render.Sprite, render.Layer } {
    const stage = cropStage(crop.kind, crop.stage);
    return .{
        .{ .image = zhu.image(stage.image), .offset = stage.offset },
        if (crop.stage == .seed) .crop else .actor,
    };
}

pub fn spawnPickup(world: *World, args: struct {
    item: item.ItemEnum,
    count: u32 = 1,
    origin: zhu.Vector2,
}) void {
    const image = zhu.image(itemConfig(args.item).icon);
    // 掉落物使用原始像素尺寸，背包图标尺寸由界面布局决定。
    const size = image.size;
    const offset = size.scale(-0.5);

    // 在图标大小范围内随机一个落点，作为出生飞散动画的终点。
    const radius = @sqrt(zhu.random.float(0, 1)) * size.maxAxis();
    const angle = zhu.random.float(0, std.math.tau);
    const scatter = zhu.Vector2.fromRadians(angle).scale(radius);

    const entity = world.createEntity();
    world.add(entity, args.origin);
    world.add(entity, item.Pickup{
        .item = args.item,
        .count = args.count,
    });
    world.add(entity, item.PickupMotion{
        .start = args.origin,
        .target = args.origin.add(scatter),
    });
    world.add(entity, motion.Shape{ .rect = .init(offset, size) });
    world.add(entity, render.Sprite{
        .image = image,
        .offset = offset,
        .size = size,
    });
    world.add(entity, render.Render{ .layer = .crop });
    world.add(entity, render.YSort{});
}

const expectEqual = std.testing.expectEqual;
test "spawnPlayer 会创建玩家实体" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();

    spawnPlayer(&world, .xy(160, 96), .down);

    const player = world.getIdentity(actor.Player).?;
    try expectEqual(160, world.get(player, component.Position).?.x);
    try expectEqual(1, world.count(motion.Velocity));
    try expectEqual(1, world.count(actor.Actor));
    try expectEqual(1, world.count(render.Sprite));
    try expectEqual(1, world.count(render.Render));
    try expectEqual(1, world.count(render.YSort));
}

test "spawnPlayer 重复调用只保留一个玩家" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();

    spawnPlayer(&world, .xy(160, 96), .down);
    spawnPlayer(&world, .xy(200, 128), .down);

    const player = world.getIdentity(actor.Player).?;
    try expectEqual(200, world.get(player, component.Position).?.x);
    try expectEqual(1, world.count(component.Position));
    try expectEqual(1, world.count(motion.Velocity));
    try expectEqual(1, world.count(actor.Actor));
}

test "spawnAnimal 会创建可漫游动物实体" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();

    const entity = spawnAnimal(&world, .cow);

    try expectEqual(actor.AnimalEnum.cow, world.get(entity, actor.Animal).?);
    try std.testing.expect(world.has(entity, actor.Npc));
    try std.testing.expect(world.has(entity, actor.Wander));
    try std.testing.expect(world.has(entity, actor.Life));
    try expectEqual(sound.Id.cow, world.get(entity, sound.Id).?);
    try expectEqual(0.4, world.get(entity, sound.Voice).?.probability);
    const life = world.get(entity, actor.Life).?;
    try std.testing.expectEqual(.normal, life.state);
    try std.testing.expect(life.timer >= 4);
    try std.testing.expect(life.timer <= 8);
    try expectEqual(null, world.get(entity, actor.Dialog));
}

test "spawnCharacter 会创建可对话 NPC 实体" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();

    const entity = spawnCharacter(&world, .lyria);

    try std.testing.expect(world.has(entity, actor.Npc));
    try std.testing.expect(world.has(entity, actor.Wander));
    try std.testing.expect(world.has(entity, actor.Interact));
    const dialog = world.get(entity, actor.Dialog).?;
    try std.testing.expect(dialog.lines.len != 0);
}
