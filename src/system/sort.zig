const ecs = @import("ecs");

const component = @import("../component.zig");
const Position = component.Position;
const Render = component.render.Render;
const YSort = component.render.YSort;

pub fn update(world: *ecs.World) void {
    var query = world.query(.{ Render, Position, YSort });
    while (query.next()) |row| {
        row.getPtr(Render).depth = row.get(Position).y;
    }
    world.sort(Render, {}, lessThan);
}

fn lessThan(_: void, lhs: Render, rhs: Render) bool {
    if (lhs.layer == rhs.layer) return lhs.depth < rhs.depth;
    return @backingInt(lhs.layer) < @backingInt(rhs.layer);
}
