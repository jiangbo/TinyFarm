const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const Map = @import("../resource.zig").Map;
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
    if (world.getResourcePtr(?Map)) |map| map.advanceAnimations(delta);
}

fn play(actor: Actor, pose: *Pose, animator: *zhu.Animator) void {
    pose.* = .{ .action = actor.action, .row = actor.frameRow() };
    const animation = actor.animation();
    animator.play(animation.clip, animation.loop);
}
