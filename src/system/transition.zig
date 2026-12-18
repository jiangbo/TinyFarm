const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");

const Position = component.Position;
const Actor = component.actor.Actor;
const Player = component.actor.Player;
const Trigger = component.map.Trigger;
const Transition = component.map.Transition;

pub fn update(world: *ecs.World) void {
    const player = world.getIdentity(Player).?;
    const position = world.get(player, Position).?;

    var query = world.query(.{Trigger});
    while (query.next()) |row| {
        const trigger = row.get(Trigger);
        if (trigger.rect.contains(position)) {
            world.add(player, Transition{
                .target = trigger.targetMap,
                .targetId = trigger.targetId,
                .facing = world.get(player, Actor).?.facing,
            });
            return;
        }
    }
}
