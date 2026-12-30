const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const config = @import("../config.zig");
const resource = @import("../resource.zig");

const World = ecs.World;
const Interact = component.actor.Interact;
const ItemId = component.item.Id;
const Chest = component.item.Chest;
const Shape = component.motion.Shape;

pub fn update(world: *World) void {
    const target = world.current(Interact) orelse return;
    const chest = world.getPtr(target, ?Chest) orelse return;
    const notices = world.getResourcePtr(resource.Notice);

    if (chest.opened) {
        const notice = notices.normal();
        notice.show(zhu.i18n.get(.@"dialogue.home_exterior.seed_cache.empty"));
        notice.target = world.entities.to(target);
        return;
    }

    // 宝箱奖励允许部分领取，背包满时剩余数量留在宝箱里。
    const inv = world.getResourcePtr(resource.Inventory);
    const items = notices.item();
    items.reset();
    var full = false;
    for (std.enums.values(ItemId)) |itemId| {
        const count = chest.items.get(itemId);
        if (count == 0) continue;

        const remaining = inv.add(itemId, count);
        chest.items.set(itemId, remaining);
        const taken = count - remaining;
        if (taken > 0) {
            const name = zhu.i18n.get(config.Item.get(itemId).name);
            const args = .{ .item = name, .count = taken };
            items.addLineI18n(.@"reward.item_gained", args);
        }
        if (remaining > 0) full = true;
    }

    if (full) {
        items.addLine(zhu.i18n.get(.@"inventory.full"));
        return;
    }

    chest.opened = true;
    const found = zhu.i18n.get(.@"dialogue.home_exterior.seed_cache.found");
    notices.normal().show(found);

    // anim_id 地图摆件已经是非循环动画，交互只负责重新播放。
    world.getPtr(target, zhu.SheetAnimator).reset();
}

fn addTestChest(world: *World, itemId: ItemId, count: u32) ecs.Entity {
    const clip = comptime [_]zhu.Animation.Frame{
        .{ .index = 0 },
        .{ .index = 1 },
    };
    var items = Chest{ .items = .initFill(0) };
    items.items.set(itemId, count);

    const sheet = zhu.Sheet.init(.{ .size = .xy(32, 16) }, .xy(16, 16));
    const animation = zhu.SheetAnimator.init(sheet, &clip)
        .withLoop(false).withPaused(true);
    const chest = world.createEntity();
    world.add(chest, items);
    world.add(chest, Interact{});
    world.add(chest, animation);
    world.add(chest, Shape{ .rect = .init(.zero, .xy(16, 16)) });
    return chest;
}

fn addTestInventory(world: *World) *resource.Inventory {
    zhu.i18n.language = .en;
    world.addResource(resource.Inventory{});
    world.addResource(resource.Notice{});
    return world.getResourcePtr(resource.Inventory);
}

test "chest 打开宝箱后保留交互区域" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const inv = addTestInventory(&world);

    const chest = addTestChest(&world, .potato, 2);
    world.setCurrent(chest, Interact);

    update(&world);

    const chestState = world.get(chest, Chest);
    const animation = world.get(chest, zhu.SheetAnimator);

    try std.testing.expectEqual(chest, world.current(Interact).?);
    try std.testing.expect(chestState.opened);
    try std.testing.expectEqual(0, chestState.items.get(.potato));
    try std.testing.expectEqual(.potato, inv.bag.get(0).?.item);
    try std.testing.expectEqual(2, inv.bag.get(0).?.count);
    try std.testing.expect(world.has(chest, Shape));
    try std.testing.expectEqual(0, animation.index);
}

test "chest 背包满时奖励留在宝箱里" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const inv = addTestInventory(&world);

    for (&inv.bag.store.stacks) |*stack| {
        stack.* = .{ .item = .hoe, .count = 1 };
    }

    const chest = addTestChest(&world, .potato, 2);
    world.setCurrent(chest, Interact);

    update(&world);

    const result = world.get(chest, Chest);
    try std.testing.expect(!result.opened);
    try std.testing.expectEqual(2, result.items.get(.potato));
    try std.testing.expect(world.has(chest, Shape));
    try std.testing.expectEqual(chest, world.current(Interact).?);
}
