const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("component.zig");
const config = @import("config.zig");

const actor = component.actor;
const farm = component.farm;
const item = component.item;
const motion = component.motion;
const render = component.render;
const sound = component.sound;
const ui = component.ui;

const World = ecs.World;
const Entity = ecs.Entity;
const Position = component.Position;
const Actor = actor.Actor;

pub fn player(world: *World, position: Position, facing: actor.Facing) void {
    if (world.current(actor.Player)) |old| world.destroyEntity(old);

    const entity = createActor(world, position, .{
        .facing = facing,
        .rows = config.player.rows,
        .animations = comptime &actor.Animations.init(config.player.animations),
    }, config.player.offset);
    world.setCurrent(entity, actor.Player);
    world.add(entity, component.map.Marker{
        .kind = .player,
        .category = .@"map.type.player",
        .description = .mapName,
    });
    world.add(entity, ui.Target{});
    world.add(entity, config.playerLight);
}

pub fn animal(world: *World, kind: actor.Animal, position: Position) Entity {
    const animals = config.animals;
    const entity = switch (kind) {
        inline else => |tag| npc(world, position, @field(animals, @tagName(tag))),
    };
    world.add(entity, kind);
    const interval = actor.Life.eatInterval;
    world.add(entity, actor.Life{
        .timer = zhu.random.float(interval * 0.5, interval),
    });
    return entity;
}

pub fn character(world: *World, id: actor.Character, position: Position) Entity {
    const characters = config.characters;
    const entity = switch (id) {
        inline else => |tag| npc(world, position, @field(characters, @tagName(tag))),
    };
    world.add(entity, id);
    return entity;
}

fn createActor(world: *World, pos: Position, role: Actor, offset: zhu.Vector2) Entity {
    const entity = world.createEntity();
    world.add(entity, pos);
    world.add(entity, motion.Velocity{});
    world.add(entity, motion.Shape{ .circle = .init(.xy(0, -5), 5) });
    world.add(entity, motion.Blocking{});

    const animation = role.animation();
    const animator = animation.animator();
    const row = role.frameRow();
    const image = animation.image(row, animator.frameIndex());
    world.add(entity, role);
    world.add(entity, actor.Pose{ .action = role.action, .row = row });
    world.add(entity, animator);
    world.add(entity, render.Sprite{
        .image = image orelse .{ .size = .all(32) },
        .offset = offset,
        .flip = role.flip(),
    });
    world.add(entity, render.Render{ .layer = .actor });
    world.add(entity, render.YSort{});
    return entity;
}

fn npc(world: *World, position: Position, comptime data: config.Npc) Entity {
    const entity = createActor(world, position, .{
        .rows = data.rows,
        .animations = comptime &actor.Animations.init(data.animations),
    }, data.offset);
    world.add(entity, actor.Npc{
        .name = data.name,
        .portrait = data.portrait,
        .dialog = data.dialog,
    });
    world.add(entity, actor.Wander{
        .home = position,
        .radius = data.wanderRadius,
        .speed = data.speed,
    });
    if (data.soundId) |id| world.add(entity, id);
    if (data.voice) |voice| world.add(entity, sound.Voice{
        .probability = voice.probability,
        .coolDown = voice.coolDown,
    });
    if (data.dialog.len != 0) world.add(entity, actor.Interact{});

    return entity;
}

pub fn crop(world: *World, position: Position, state: farm.Crop) Entity {
    const sprite, const layer = cropSprite(state);
    const entity = world.createEntity();
    world.add(entity, state);
    world.add(entity, position);
    world.add(entity, sprite);
    world.add(entity, render.Render{ .layer = layer });
    world.add(entity, render.YSort{});
    return entity;
}

pub fn cropSprite(state: farm.Crop) struct { render.Sprite, render.Layer } {
    const info = config.cropStage(state.kind, state.stage);
    return .{
        .{ .image = zhu.image(info.image), .offset = info.offset },
        if (state.stage == .seed) .crop else .actor,
    };
}

pub fn pickup(world: *World, args: struct {
    item: item.Id,
    count: u32 = 1,
    origin: zhu.Vector2,
}) void {
    const image = zhu.image(config.Item.get(args.item).icon);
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
