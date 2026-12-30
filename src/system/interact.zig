const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const Map = @import("../resource.zig").Map;

const World = ecs.World;
const Entity = ecs.Entity;
const Position = component.Position;
const Player = component.actor.Player;
const Interact = component.actor.Interact;
const Cooldown = Interact.Cooldown;
const Dialog = component.actor.Dialog;
const Shape = component.motion.Shape;

pub fn update(world: *World, delta: f32) void {
    var cooldowns = world.query(.{Cooldown}).reverse();
    while (cooldowns.next()) |row| {
        const timer = &row.getPtr(Cooldown).timer;
        if (timer.updateRunning(delta)) continue;
        world.remove(row.entity, Cooldown);
    }

    world.clearCurrent(Interact);

    // 对话中按键由 dialog 系统消费，不再重新寻找目标。
    if (world.current(Dialog) != null) return;
    if (!zhu.action.pressed(.interact)) return;

    const player = world.current(Player).?;
    const target = findTarget(world, player) orelse return;
    if (world.get(target, ?component.event.OpenPopup)) |popup| {
        world.addEvent(popup);
        return;
    }
    world.setCurrent(target, Interact);
}

fn findTarget(world: *const World, player: Entity) ?Entity {
    const pos = world.get(player, Position);
    const facing = world.get(player, component.actor.Actor).facing;

    const ts = world.getResourcePtr(Map).grid.cellSize().x;
    const probeSize = ts + 4 * 2;
    const half = probeSize / 2;
    const origin = pos.add(switch (facing) {
        .down => zhu.Vector2.xy(-half, ts - half),
        .up => zhu.Vector2.xy(-half, -ts - half),
        .right => zhu.Vector2.xy(ts - half, -half),
        .left => zhu.Vector2.xy(-ts - half, -half),
    });
    const probe = Shape{ .rect = .init(origin, .all(probeSize)) };
    const playerCenter = world.get(player, Shape).offset(pos).toRect().center();

    var bestEntity: ?Entity = null;
    var bestDist2: f32 = std.math.inf(f32);
    var query = world.queryNot(.{ Interact, Position, Shape }, .{Cooldown});
    while (query.next()) |row| {
        const body = row.get(Shape).offset(row.get(Position));
        if (!body.intersect(probe)) continue;

        const dist2 = playerCenter.sub(body.toRect().center()).length2();
        if (dist2 < bestDist2) {
            bestDist2 = dist2;
            bestEntity = row.entity;
        }
    }
    return bestEntity;
}
