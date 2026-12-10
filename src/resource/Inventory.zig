const std = @import("std");
const zhu = @import("zhu");

const component = @import("../component.zig");
const factory = @import("../factory.zig");

const ItemEnum = component.item.ItemEnum;
pub const Bag = zhu.extend.slot.BagT(ItemEnum, 40, stackLimit, .{
    .hotbar = 10,
    .autoBind = true,
});
const Self = @This();

pub const Stack = Bag.Stack;
pub const Use = union(enum) { none, full, item: Stack };

bag: Bag = .{},

fn stackLimit(itemType: ItemEnum) u32 {
    // 叠加上限由物品配置决定，库存逻辑只执行规则。
    return factory.itemConfig(itemType).limit;
}

pub fn reset(self: *Self) void {
    self.bag.reset();
}

pub fn add(self: *Self, itemType: ItemEnum, count: u32) u32 {
    return self.bag.add(itemType, count);
}

pub fn active(self: *const Self) ?ItemEnum {
    return self.bag.active();
}

pub fn use(self: *Self, itemType: ItemEnum, count: u32) bool {
    std.debug.assert(count > 0);
    return self.bag.subAll(itemType, count);
}

pub fn useAt(self: *Self, index: usize) Use {
    const slot = self.bag.get(index) orelse return .none;
    const product = factory.itemConfig(slot.item).product orelse return .none;
    if (!self.bag.useAt(index, product)) return .full;
    return .{ .item = product };
}
