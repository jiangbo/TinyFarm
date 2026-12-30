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

test "chest 背包满时奖励留在宝箱里" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    zhu.i18n.language = .en;
    world.addResource(resource.Inventory{});
    world.addResource(resource.Notice{});
    const inv = world.getResourcePtr(resource.Inventory);

    for (&inv.bag.store.stacks) |*stack| {
        stack.* = .{ .item = .hoe, .count = 1 };
    }

    var rewards = Chest{ .items = .initFill(0) };
    rewards.items.set(.potato, 2);
    const chest = world.createCurrentEntity(Interact);
    world.add(chest, rewards);

    update(&world);

    const result = world.get(chest, Chest);
    try std.testing.expect(!result.opened);
    try std.testing.expectEqual(2, result.items.get(.potato));
}
