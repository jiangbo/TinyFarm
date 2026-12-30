const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");

const event = component.event;
const Position = component.Position;
const Emit = component.sound.Emit;
const Id = component.sound.Id;

pub fn update(world: *ecs.World) void {
    playEvents(world);
    playEntities(world);
}

fn playEvents(world: *ecs.World) void {
    const sounds = world.getEvent(event.SoundPlay);
    for (sounds) |evt| zhu.sound.play(evt.id);
    world.clearEvent(event.SoundPlay);
}

fn playEntities(world: *ecs.World) void {
    var query = world.query(.{ Position, Id, Emit });
    while (query.next()) |row| {
        const position = row.get(Position);
        const id = row.get(Id);
        const view = zhu.camera.worldRect();
        if (!view.contains(position)) continue;

        const center = view.center();
        const halfWidth = view.size.x * 0.5;
        const offset = (position.x - center.x) / halfWidth;
        const pan = std.math.clamp(offset, -1, 1);

        _ = zhu.sound.playOption(id, .{
            .left = 1 - @max(pan, 0),
            .right = 1 + @min(pan, 0),
        });
    }
    world.clear(Emit);
}
