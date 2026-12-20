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
const Hit = component.map.Hit;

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
    const playerPos = targetCenter(world, player);

    markFacingHits(world, player);
    defer world.clear(Hit);

    var bestEntity: ?Entity = null;
    var bestDist2: f32 = std.math.inf(f32);

    var query = world.queryNot(.{ Hit, Interact, Position }, .{Cooldown});
    while (query.next()) |row| {
        const pos = targetCenter(world, row.entity);
        const dist2 = playerPos.sub(pos).length2();
        if (dist2 < bestDist2) {
            bestDist2 = dist2;
            bestEntity = row.entity;
        }
    }

    const target = bestEntity orelse return;
    if (world.has(target, component.map.Rest)) {
        world.addEvent(component.event.OpenPopup{ .rest = {} });
        return;
    }
    world.setCurrent(target, Interact);
}

/// 标记玩家正前方探测框范围内所有实体的 Hit 组件。
fn markFacingHits(world: *World, player: Entity) void {
    const pos = world.get(player, Position);
    const facing = world.get(player, component.actor.Actor).facing;

    const ts = world.getResource(Map).grid.cellSize().x;
    const probeSize = ts + 4 * 2;
    const half = probeSize / 2;
    const origin = pos.add(switch (facing) {
        .down => zhu.Vector2.xy(-half, ts - half),
        .up => zhu.Vector2.xy(-half, -ts - half),
        .right => zhu.Vector2.xy(ts - half, -half),
        .left => zhu.Vector2.xy(-ts - half, -half),
    });
    const rect = zhu.Rect.init(origin, .all(probeSize));

    var query = world.query(.{ Position, Shape });
    while (query.next()) |row| {
        const position = row.get(Position);
        const body = row.get(Shape);
        if (body.offset(position).intersect(Shape{ .rect = rect })) {
            row.add(world, Hit{});
        }
    }
}

fn targetCenter(world: *const World, entity: Entity) Position {
    const position = world.get(entity, Position);
    const shape = world.get(entity, Shape);
    return shape.offset(position).toRect().center();
}

const testMap: Map = .{
    .id = .school,
    .grid = .{ .width = 3, .height = 3, .cellSide = 16 },
};

fn addTestPlayer(world: *World, position: Position) Entity {
    const player = world.createCurrentEntity(Player);
    world.add(player, position);
    world.add(player, component.actor.Actor{ .facing = .down });
    world.add(player, Shape{ .circle = .init(.xy(0, -5), 5) });
    return player;
}

fn addTestNpc(world: *World, position: Position) Entity {
    const npc = world.createEntity();
    world.add(npc, position);
    world.add(npc, Shape{ .circle = .init(.xy(0, -5), 5) });
    world.add(npc, Interact{});
    world.add(npc, component.actor.Npc{ .dialog = &.{.@"dialogue.greeter.hi"} });
    return npc;
}

test "interact 触发交互会给最近目标挂交互标记" {
    zhu.window.resetInput();
    defer zhu.window.resetInput();

    var world = World.init(std.testing.allocator);
    defer world.deinit();
    world.addResource(testMap);

    _ = addTestPlayer(&world, .xy(0, 0));
    const near = addTestNpc(&world, .xy(0, 10));
    const far = addTestNpc(&world, .xy(0, 18));

    zhu.window.testing.setAction(.interact, true);
    update(&world, 0);

    try std.testing.expectEqual(near, world.current(Interact).?);
    try std.testing.expect(world.current(Interact) != far);
    try std.testing.expectEqual(0, world.count(Hit));
}

test "interact 冷却中的 NPC 让位给宝箱，到期后恢复优先选择" {
    zhu.window.resetInput();
    defer zhu.window.resetInput();

    var world = World.init(std.testing.allocator);
    defer world.deinit();
    world.addResource(testMap);

    _ = addTestPlayer(&world, .xy(0, 0));
    const npc = addTestNpc(&world, .xy(0, 10));
    world.add(npc, Cooldown{ .timer = .init(0.35) });

    const chest = world.createEntity();
    world.add(chest, Position.xy(0, 18));
    world.add(chest, Shape{ .rect = .init(.xy(-5, -5), .all(10)) });
    world.add(chest, Interact{});
    world.add(chest, component.item.Chest{});

    zhu.window.testing.setAction(.interact, true);
    update(&world, 0.25);
    try std.testing.expectEqual(chest, world.current(Interact).?);

    zhu.window.resetInput();
    zhu.window.testing.setAction(.interact, true);
    update(&world, 0.10);
    try std.testing.expectEqual(npc, world.current(Interact).?);
}

test "interact 对话中不会重新寻找目标" {
    zhu.window.resetInput();
    defer zhu.window.resetInput();

    var world = World.init(std.testing.allocator);
    defer world.deinit();
    world.addResource(testMap);

    _ = addTestPlayer(&world, .xy(0, 0));
    const talking = addTestNpc(&world, .xy(0, 10));
    const target = addTestNpc(&world, .xy(0, 10));
    world.setCurrent(talking, Dialog);

    zhu.window.testing.setAction(.interact, true);
    update(&world, 0);

    try std.testing.expectEqual(talking, world.current(Dialog).?);
    try std.testing.expectEqual(null, world.current(Interact));
    try std.testing.expect(world.has(target, Interact));
}

test "interact 下一帧会清理上一次交互目标" {
    zhu.window.resetInput();
    defer zhu.window.resetInput();

    var world = World.init(std.testing.allocator);
    defer world.deinit();

    const target = world.createEntity();
    world.setCurrent(target, Interact);

    update(&world, 0);

    try std.testing.expectEqual(null, world.current(Interact));
}

test "interact 玩家紧贴 NPC 上方朝下时探测框能命中" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    world.addResource(testMap);

    // 玩家朝下站在 NPC 正上方，两圆相切：NPC 脚底恰在 pos.y+10。
    const player = addTestPlayer(&world, .xy(0, 0));
    const npc = addTestNpc(&world, .xy(0, 10));

    markFacingHits(&world, player);
    defer world.clear(Hit);

    // 修复前 down 探测框近边在 pos.y+12，会漏掉相切的 NPC。
    try std.testing.expect(world.has(npc, Hit));
}
