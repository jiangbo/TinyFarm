const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const config = @import("../config.zig");
const Inventory = @import("../resource/Inventory.zig");
const Notice = @import("../resource/Notice.zig");

const Player = component.actor.Player;
const Position = component.Position;
const Shape = component.motion.Shape;
const Pickup = component.item.Pickup;
const PickupMotion = component.item.PickupMotion;
const event = component.event;
const World = ecs.World;

const arcHeight: f32 = 6;

pub fn update(world: *World, delta: f32) void {
    updateMotion(world, delta);

    const player = world.current(Player).?;
    const playerShape = worldShape(world, player) orelse return;
    var gained: component.item.Counts = .initFill(0);
    var hasGains, var full = .{ false, false };

    var query = world.queryNot(.{ Pickup, Position, Shape }, .{PickupMotion}).reverse();
    while (query.next()) |row| {
        const pickup = row.getPtr(Pickup);
        const pickupShape = row.get(Shape).offset(row.get(Position));
        if (!playerShape.intersect(pickupShape)) continue;

        const inv = world.getResource(Inventory);
        const remaining = inv.add(pickup.item, pickup.count);
        const taken = pickup.count - remaining;
        pickup.count = remaining;

        if (taken > 0) {
            gained.getPtr(pickup.item).* += taken;
            hasGains = true;
        }
        if (remaining > 0) {
            full = true;
            continue;
        }

        world.destroyEntity(row.entity);
        world.addEvent(event.SoundPlay{ .id = .pickup });
    }

    if (!hasGains and !full) return;
    const notice = world.getResource(Notice).normal();
    if (!hasGains) {
        // 满包时每帧都会重试，不覆盖仍在显示的提示。
        if (notice.timer <= 0) notice.show(zhu.i18n.get(.@"inventory.full"));
        return;
    }

    notice.reset();
    for (std.enums.values(config.Item.Id)) |item| {
        const count = gained.get(item);
        if (count == 0) continue;
        const name = zhu.i18n.get(config.Item.get(item).name);
        notice.addLineI18n(.@"reward.item_gained", .{ .item = name, .count = count });
    }
    if (full) notice.addLine(zhu.i18n.get(.@"inventory.full"));
}

fn updateMotion(world: *World, delta: f32) void {
    var query = world.query(.{ PickupMotion, Position }).reverse();
    while (query.next()) |row| {
        const motion = row.getPtr(PickupMotion);
        const pos = row.getPtr(Position);

        const running = motion.timer.updateRunning(delta);
        const t = motion.timer.progress();
        const eased = zhu.ease.cubeOut(t);

        // 位置沿水平散射方向插值，Y 轴额外叠加抛物线弧度。
        pos.* = motion.start.mix(motion.target, eased);
        pos.y -= @sin(t * std.math.pi) * arcHeight;

        if (running) continue;
        pos.* = motion.target;
        world.remove(row.entity, PickupMotion);
    }
}

fn worldShape(world: *const World, entity: ecs.Entity) ?Shape {
    const position = world.get(entity, ?Position) orelse return null;
    const shape = world.get(entity, ?Shape) orelse return null;
    return shape.offset(position);
}

fn addTestInventory(world: *World) *Inventory {
    zhu.i18n.language = .en;
    world.addResource(Inventory{});
    world.addResource(Notice{});
    return world.getResource(Inventory);
}

test "pickup 飞散期间不会被拾取" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    _ = addTestInventory(&world);

    const player = world.createCurrentEntity(Player);
    world.add(player, Position.xy(0, 0));
    world.add(player, Shape{ .circle = .init(.zero, 6) });

    const pickup = world.createEntity();
    world.add(pickup, Position.xy(0, 0));
    world.add(pickup, Pickup{ .item = .potato });
    world.add(pickup, PickupMotion{
        .start = .zero,
        .target = .xy(8, 0),
        .timer = .init(0.1),
    });
    world.add(pickup, Shape{ .rect = .init(.xy(-5, -5), .xy(10, 10)) });

    update(&world, 0.05);

    try std.testing.expect(world.get(pickup, ?Pickup) != null);
    try std.testing.expectEqual(0, world.getEvent(event.SoundPlay).len);
}

test "pickup 碰撞后会被销毁并播放音效" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const inv = addTestInventory(&world);

    const player = world.createCurrentEntity(Player);
    world.add(player, Position.xy(0, 0));
    world.add(player, Shape{ .circle = .init(.zero, 6) });

    const pickup = world.createEntity();
    world.add(pickup, Position.xy(0, 0));
    world.add(pickup, Pickup{ .item = .potato, .count = 2 });
    world.add(pickup, Shape{ .rect = .init(.xy(-5, -5), .xy(10, 10)) });

    update(&world, 0.016);

    try std.testing.expectEqual(null, world.get(pickup, ?Pickup));
    try std.testing.expectEqual(.potato, inv.bag.get(0).?.item);
    try std.testing.expectEqual(2, inv.bag.get(0).?.count);

    const sounds = world.getEvent(event.SoundPlay);
    try std.testing.expectEqual(1, sounds.len);
    try std.testing.expectEqual(.pickup, sounds[0].id);
}

test "背包满时 pickup 不会消失" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const inv = addTestInventory(&world);

    const player = world.createCurrentEntity(Player);
    world.add(player, Position.xy(0, 0));
    world.add(player, Shape{ .circle = .init(.zero, 6) });

    for (&inv.bag.store.stacks) |*stack| {
        stack.* = .{ .item = .hoe, .count = 1 };
    }

    const pickup = world.createEntity();
    world.add(pickup, Position.xy(0, 0));
    world.add(pickup, Pickup{ .item = .potato, .count = 2 });
    world.add(pickup, Shape{ .rect = .init(.xy(-5, -5), .xy(10, 10)) });

    update(&world, 0.016);

    try std.testing.expectEqual(@as(u32, 2), world.get(pickup, Pickup).count);
    try std.testing.expectEqual(0, world.getEvent(event.SoundPlay).len);
}

test "背包只有部分空间时 pickup 只减少已拾取数量" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const inv = addTestInventory(&world);

    const player = world.createCurrentEntity(Player);
    world.add(player, Position.xy(0, 0));
    world.add(player, Shape{ .circle = .init(.zero, 6) });

    for (&inv.bag.store.stacks) |*stack| {
        stack.* = .{ .item = .hoe, .count = 1 };
    }
    const limit = config.Item.get(.potato).limit;
    inv.bag.store.stacks[0] = .{ .item = .potato, .count = limit - 1 };

    const pickup = world.createEntity();
    world.add(pickup, Position.xy(0, 0));
    world.add(pickup, Pickup{ .item = .potato, .count = 3 });
    world.add(pickup, Shape{ .rect = .init(.xy(-5, -5), .xy(10, 10)) });

    update(&world, 0.016);

    try std.testing.expectEqual(limit, inv.bag.get(0).?.count);
    try std.testing.expectEqual(@as(u32, 2), world.get(pickup, Pickup).count);
    try std.testing.expectEqual(0, world.getEvent(event.SoundPlay).len);
}
