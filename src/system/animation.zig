const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const Map = @import("../resource/Map.zig");
const Action = component.actor.Action;
const Actor = component.actor.Actor;
const Busy = component.actor.Busy;
const UseFrame = component.actor.UseFrame;
const Pose = component.actor.Pose;
const Sprite = component.render.Sprite;

pub fn update(world: *ecs.World, delta: f32) void {
    var objects = world.queryNot(.{ zhu.Animator, Sprite }, .{Actor});
    while (objects.next()) |row| {
        const animator = row.getPtr(zhu.Animator);
        if (animator.update(delta))
            row.getPtr(Sprite).image = animator.image();
    }

    var query = world.query(.{ Actor, Pose, zhu.Animator, Sprite });
    while (query.next()) |row| {
        const actor = row.getPtr(Actor);
        const pose = row.getPtr(Pose);
        const animator = row.getPtr(zhu.Animator);
        const sprite = row.getPtr(Sprite);
        sprite.flip = actor.flip();
        if (pose.action != actor.action or pose.row != actor.frameRow()) {
            play(actor.*, pose, animator);
        }
        if (!animator.advance(delta)) continue;

        while (animator.nextStep()) |step| switch (step) {
            .start, .next, .loop => |extend| {
                if (extend == 0) continue;

                // 进入关键帧时记录标记，保留追帧途中的动作。
                query.add(world, row.entity, UseFrame{});
            },
            .end => {
                if (!world.has(row.entity, Busy)) continue;

                // 工具动画完整播放后恢复待机。
                world.remove(row.entity, Busy);
                actor.action = .idle;
                play(actor.*, pose, animator);
                break;
            },
        };
        sprite.image = animator.imageRow(pose.row);
    }
    if (world.getResourcePtr(Map)) |current| current.advanceAnimations(delta);
}

fn play(actor: Actor, pose: *Pose, animator: *zhu.Animator) void {
    pose.* = .{ .action = actor.action, .row = actor.frameRow() };
    animator.play(actor.animations.getAssertContains(actor.action));
}

const Animations = component.actor.Animations;
const testImage: zhu.Image.Static =
    .@"farm-rpg/Character and Portrait/Character/Pre-made/Alex/Idle.png";

fn testClip(frames: zhu.Animation.Frames) zhu.Animation {
    const image = zhu.Image.Ref{ .static = testImage };
    return .{ .image = image, .size = .xy(32, 32), .frames = frames };
}

fn addIdle(world: *ecs.World, entity: ecs.Entity, animations: *const Animations) void {
    const clip = animations.getAssertContains(.idle);
    world.add(entity, Pose{});
    world.add(entity, zhu.Animator.from(clip));
}

test "动画系统会按角色方向行更新精灵" {
    const frames = [_]zhu.Animation.Frame{.{ .index = 0 }};
    const image = zhu.image(testImage);

    var world = ecs.World.init(std.testing.allocator);
    defer world.deinit();

    const entity = world.createEntity();
    const clip = testClip(&frames);
    const animations = &Animations.init(.{ .idle = clip, .walk = clip });
    world.add(entity, Actor{
        .action = .walk,
        .facing = .left,
        .animations = animations,
    });
    addIdle(&world, entity, animations);
    world.add(entity, Sprite{ .image = image });

    update(&world, 0);

    const sprite = world.get(entity, Sprite).?;
    try std.testing.expect(sprite.flip);
    try std.testing.expectEqual(image.offset.y + 64, sprite.image.offset.y);
}

test "负数行号表示翻转" {
    const frames = [_]zhu.Animation.Frame{.{ .index = 0 }};
    const image = zhu.image(testImage);

    var world = ecs.World.init(std.testing.allocator);
    defer world.deinit();

    const entity = world.createEntity();
    const animations = &Animations.init(.{ .idle = testClip(&frames) });
    world.add(entity, Actor{
        .action = .idle,
        .facing = .right,
        .rows = .{ 1, 2, 3, -1 },
        .animations = animations,
    });
    addIdle(&world, entity, animations);
    world.add(entity, Sprite{ .image = image });

    update(&world, 0);

    const sprite = world.get(entity, Sprite).?;
    try std.testing.expect(sprite.flip);
    try std.testing.expectEqual(image.offset.y, sprite.image.offset.y);
}

fn toolAnimations(frames: zhu.Animation.Frames) Animations {
    const idle = testClip(frames);
    var hoe = idle;
    hoe.loop = false;
    return .init(.{ .idle = idle, .hoe = hoe });
}

test "工具动画结束后解除忙碌状态" {
    const frames = [_]zhu.Animation.Frame{
        .{ .index = 0 },
    };
    const image = zhu.image(testImage);

    var world = ecs.World.init(std.testing.allocator);
    defer world.deinit();

    const entity = world.createEntity();
    const animations = &toolAnimations(&frames);
    world.add(entity, Actor{
        .action = .hoe,
        .animations = animations,
    });
    addIdle(&world, entity, animations);
    world.add(entity, Sprite{ .image = image });
    world.add(entity, Busy{});

    update(&world, 0.01);
    update(&world, 0.2);

    try std.testing.expect(!world.has(entity, Busy));
    try std.testing.expectEqual(Action.idle, world.get(entity, Actor).?.action);
}

test "动画进入关键帧时挂上生效标记" {
    const frames = [_]zhu.Animation.Frame{
        .{ .index = 0 },
        .{ .index = 1, .extend = 1 },
    };
    const image = zhu.image(testImage);

    var world = ecs.World.init(std.testing.allocator);
    defer world.deinit();

    const entity = world.createEntity();
    const animations = &toolAnimations(&frames);
    world.add(entity, Actor{ .action = .hoe, .animations = animations });
    addIdle(&world, entity, animations);
    world.add(entity, Sprite{ .image = image });
    world.add(entity, Busy{});

    update(&world, 0.01);
    try std.testing.expect(!world.has(entity, UseFrame));

    update(&world, 0.11);

    try std.testing.expect(world.has(entity, UseFrame));
}
