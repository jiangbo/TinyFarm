const ecs = @import("ecs");

const component = @import("../component.zig");

const Position = component.Position;
const Actor = component.actor.Actor;
const Player = component.actor.Player;
const Trigger = component.map.Trigger;
const Encounter = component.map.Encounter;
const Shape = component.motion.Shape;
const Transition = component.map.Transition;

pub fn update(world: *ecs.World, delta: f32) void {
    const player = world.current(Player).?;
    const position = world.get(player, Position);

    var query = world.query(.{Trigger});
    while (query.next()) |row| {
        const trigger = row.get(Trigger);
        if (trigger.rect.contains(position)) {
            world.add(player, Transition{
                .target = trigger.targetMap,
                .targetId = trigger.targetId,
                .facing = world.get(player, Actor).facing,
            });
            return;
        }
    }

    const touch = world.get(player, Shape).offset(position).pad(-4);
    var target: ?ecs.Entity = null;
    var enemies = world.query(.{ Encounter, Position, Shape });
    while (enemies.next()) |row| {
        const encounter = row.getPtr(Encounter);
        encounter.cooldown = @max(0, encounter.cooldown - delta);
        if (encounter.cooldown > 0 or target != null) continue;
        const body = row.get(Shape).offset(row.get(Position));
        if (touch.intersect(body)) target = row.entity;
    }
    if (target) |enemy| world.setCurrent(enemy, Encounter);
}
