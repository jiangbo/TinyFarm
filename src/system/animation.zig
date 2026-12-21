const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const Map = @import("../resource.zig").Map;
const Action = component.actor.Action;
const Actor = component.actor.Actor;
const Busy = component.actor.Busy;
const UseFrame = component.actor.UseFrame;
const Pose = component.actor.Pose;
const Sprite = component.render.Sprite;

pub fn update(world: *ecs.World, delta: f32) void {
    var objects = world.query(.{ zhu.SheetAnimator, Sprite });
    while (objects.next()) |row| {
        const animator = row.getPtr(zhu.SheetAnimator);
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

        while (animator.nextEvent()) |event| switch (event) {
            .start, .next, .loop => |value| {
                if (value == 0) continue;

                // 进入关键帧时记录标记，保留追帧途中的动作。
                row.add(world, UseFrame{});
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
        const animation = actor.animation();
        if (animation.image(pose.row, animator.frameIndex())) |image| {
            sprite.image = image;
        }
    }
    if (world.getResource(?Map)) |current| current.advanceAnimations(delta);
}

fn play(actor: Actor, pose: *Pose, animator: *zhu.Animator) void {
    pose.* = .{ .action = actor.action, .row = actor.frameRow() };
    const animation = actor.animation();
    animator.play(animation.clip, animation.loop);
}

const Animations = component.actor.Animations;

fn testAnimation(clip: zhu.Animation.Clip) zhu.Animation {
    return .{ .source = .{ .name = .cow }, .clip = clip };
}

fn addIdle(world: *ecs.World, entity: ecs.Entity, animations: *const Animations) void {
    const animation = animations.getAssertContains(.idle);
    world.add(entity, Pose{});
    world.add(entity, animation.animator());
}

test "动画系统会按角色方向行更新精灵" {
    const clip = [_]zhu.Animation.Frame{.{ .index = 0 }};
    const image = zhu.frames(.cow).get(0);

    var world = ecs.World.init(std.testing.allocator);
    defer world.deinit();

    const entity = world.createEntity();
    const animation = testAnimation(&clip);
    const animations = &Animations.init(.{ .idle = animation, .walk = animation });
    world.add(entity, Actor{
        .action = .walk,
        .facing = .left,
        .animations = animations,
    });
    addIdle(&world, entity, animations);
    world.add(entity, Sprite{ .image = image });

    update(&world, 0);

    const sprite = world.get(entity, Sprite);
    try std.testing.expect(sprite.flip);
    const expected = zhu.frames(.cow).at(0, 2);
    try std.testing.expectEqual(expected, sprite.image);
}

test "负数行号表示翻转" {
    const clip = [_]zhu.Animation.Frame{.{ .index = 0 }};
    const image = zhu.frames(.cow).get(0);

    var world = ecs.World.init(std.testing.allocator);
    defer world.deinit();

    const entity = world.createEntity();
    const animations = &Animations.init(.{ .idle = testAnimation(&clip) });
    world.add(entity, Actor{
        .action = .idle,
        .facing = .right,
        .rows = .{ 1, 2, 3, -1 },
        .animations = animations,
    });
    addIdle(&world, entity, animations);
    world.add(entity, Sprite{ .image = image });

    update(&world, 0);

    const sprite = world.get(entity, Sprite);
    try std.testing.expect(sprite.flip);
    try std.testing.expectEqual(image, sprite.image);
}

fn toolAnimations(clip: zhu.Animation.Clip) Animations {
    const idle = testAnimation(clip);
    var hoe = idle;
    hoe.loop = false;
    return .init(.{ .idle = idle, .hoe = hoe });
}

test "工具动画结束后解除忙碌状态" {
    const clip = [_]zhu.Animation.Frame{
        .{ .index = 0 },
    };
    const image = zhu.frames(.cow).get(0);

    var world = ecs.World.init(std.testing.allocator);
    defer world.deinit();

    const entity = world.createEntity();
    const animations = &toolAnimations(&clip);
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
    try std.testing.expectEqual(Action.idle, world.get(entity, Actor).action);
}

test "动画进入关键帧时挂上生效标记" {
    const clip = [_]zhu.Animation.Frame{
        .{ .index = 0 },
        .{ .index = 1, .event = 1 },
    };
    const image = zhu.frames(.cow).get(0);

    var world = ecs.World.init(std.testing.allocator);
    defer world.deinit();

    const entity = world.createEntity();
    const animations = &toolAnimations(&clip);
    world.add(entity, Actor{ .action = .hoe, .animations = animations });
    addIdle(&world, entity, animations);
    world.add(entity, Sprite{ .image = image });
    world.add(entity, Busy{});

    update(&world, 0.01);
    try std.testing.expect(!world.has(entity, UseFrame));

    update(&world, 0.11);

    try std.testing.expect(world.has(entity, UseFrame));
}
