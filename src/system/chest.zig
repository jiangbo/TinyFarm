const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const config = @import("../config.zig");
const Inventory = @import("../resource/Inventory.zig");
const Notice = @import("../resource/Notice.zig");

const World = ecs.World;
const Interact = component.actor.Interact;
const ItemEnum = component.item.ItemEnum;
const Chest = component.item.Chest;
const Shape = component.motion.Shape;

pub fn update(world: *World) void {
    const target = world.getIdentity(Interact) orelse return;
    if (!world.has(target, Chest)) return;

    const chest = world.getPtr(target, Chest).?;
    const notice = world.getResourcePtr(Notice).?;

    // 宝箱奖励允许部分领取，背包满时剩余数量留在宝箱里。
    const inv = world.getResourcePtr(Inventory).?;
    notice.reset();
    var full = false;
    for (std.enums.values(ItemEnum)) |itemType| {
        const count = chest.items.get(itemType);
        if (count == 0) continue;

        const remaining = inv.add(itemType, count);
        chest.items.set(itemType, remaining);
        const taken = count - remaining;
        if (taken > 0) {
            const name = zhu.i18n.get(config.item(itemType).name);
            const args = .{ .item = name, .count = taken };
            notice.addLineI18n(.@"reward.item_gained", args);
        }
        if (remaining > 0) full = true;
    }

    if (full) {
        notice.addLine(zhu.i18n.get(.@"inventory.full"));
        return;
    }

    chest.opened = true;

    // anim_id 地图摆件已经是非循环动画，交互只负责重新播放。
    world.getPtr(target, zhu.SheetAnimator).?.reset();
    world.remove(target, Shape);
}

fn addTestChest(world: *World, itemType: ItemEnum, count: u32) ecs.Entity {
    const frames = comptime [_]zhu.Animation.Frame{
        .{ .index = 0 },
        .{ .index = 1 },
    };
    var items = Chest{ .items = .initFill(0) };
    items.items.set(itemType, count);

    const sheet = zhu.Sheet.init(.{ .size = .xy(32, 16) }, .xy(16, 16));
    const animation = zhu.SheetAnimator.init(sheet, &frames)
        .withLoop(false).withPaused(true);
    const chest = world.createEntity();
    world.add(chest, items);
    world.add(chest, Interact{});
    world.add(chest, animation);
    world.add(chest, Shape{ .rect = .init(.zero, .xy(16, 16)) });
    return chest;
}

fn addTestInventory(world: *World) *Inventory {
    zhu.i18n.language = .en;
    world.addResource(Inventory{});
    world.addResource(Notice{});
    return world.getResourcePtr(Inventory).?;
}

test "chest 交互会打开宝箱并移除碰撞" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const inv = addTestInventory(&world);

    const chest = addTestChest(&world, .potato, 2);
    world.setIdentity(chest, Interact);

    update(&world);

    const chestState = world.get(chest, Chest).?;
    const animation = world.get(chest, zhu.SheetAnimator).?;

    try std.testing.expectEqual(chest, world.getIdentity(Interact).?);
    try std.testing.expect(chestState.opened);
    try std.testing.expectEqual(0, chestState.items.get(.potato));
    try std.testing.expectEqual(.potato, inv.bag.get(0).?.item);
    try std.testing.expectEqual(2, inv.bag.get(0).?.count);
    try std.testing.expectEqual(null, world.get(chest, Shape));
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
    world.setIdentity(chest, Interact);

    update(&world);

    const result = world.get(chest, Chest).?;
    try std.testing.expect(!result.opened);
    try std.testing.expectEqual(2, result.items.get(.potato));
    try std.testing.expect(world.has(chest, Shape));
    try std.testing.expectEqual(chest, world.getIdentity(Interact).?);
}
