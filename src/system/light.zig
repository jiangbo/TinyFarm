const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const resource = @import("../resource.zig");

const event = component.event;
const Enabled = component.light.Enabled;
const Night = component.light.Night;
const Day = component.light.Day;
const Pending = component.light.Pending;

// 环境光关键帧（乘法光照图底色，正午为纯白原色）。
const ambientFrames = [_]struct { hour: f32, color: zhu.Color }{
    .{ .hour = 4, .color = .rgb(38, 42, 72) },
    .{ .hour = 6, .color = .rgb(190, 145, 115) },
    .{ .hour = 9, .color = .rgb(245, 240, 230) },
    .{ .hour = 14, .color = .rgb(255, 255, 255) },
    .{ .hour = 18, .color = .rgb(220, 140, 95) },
    .{ .hour = 22, .color = .rgb(38, 42, 72) },
};

pub fn update(world: *ecs.World) void {
    const clock = world.getResource(resource.Clock);
    const current = world.getResourcePtr(resource.Map);
    if (current.props.outdoor) current.props.ambient = ambientAt(clock.hourOfDay());

    const night = clock.isNight();
    updatePending(world, night);
    updateDayNightChanged(world, night);

    const player = world.current(component.actor.Player) orelse return;
    const settings = world.getResource(resource.Settings);
    const allowed = !current.props.outdoor or night;
    if (settings.lightOn and allowed) {
        world.add(player, Enabled{});
    } else {
        world.remove(player, Enabled);
    }
}

fn ambientAt(hour: f32) zhu.Color {
    var left = ambientFrames[0];
    if (hour < left.hour) return left.color;
    for (ambientFrames[1..]) |right| {
        if (hour < right.hour) {
            const progress = (hour - left.hour) / (right.hour - left.hour);
            return left.color.mix(right.color, zhu.ease.smoothstep(progress));
        }
        left = right;
    }
    return left.color;
}

fn updateDayNightChanged(world: *ecs.World, night: bool) void {
    // 时间系统已经维护当前昼夜状态，这里只消费昼夜切换事件。
    if (world.getEvent(event.DayNightChanged).len == 0) return;

    world.clear(Enabled);
    if (night) {
        var query = world.query(.{Night});
        while (query.next()) |row| row.add(world, Enabled{});
    } else {
        var query = world.query(.{Day});
        while (query.next()) |row| row.add(world, Enabled{});
    }
}

fn updatePending(world: *ecs.World, night: bool) void {
    // 新生成的灯光只同步一次初始昼夜状态。
    var query = world.query(.{Pending});
    while (query.next()) |row| {
        const enabled = if (night) world.has(row.entity, Night) //
            else world.has(row.entity, Day);
        if (enabled) world.add(row.entity, Enabled{});
    }
    world.clear(Pending);
}
