const std = @import("std");
const zhu = @import("zhu");

const component = @import("../component.zig");
const config = @import("../config.zig");

const ItemEnum = component.item.ItemEnum;
pub const capacity = 40;
pub const Bag = zhu.extend.slot.BagT(ItemEnum, capacity, stackLimit, .{
    .hotbar = 10,
    .autoBind = true,
});
const Self = @This();

pub const Stack = Bag.Stack;
pub const Use = union(enum) { none, full, item: Stack };

bag: Bag = .{},
gold: u32 = 0,

fn stackLimit(itemType: ItemEnum) u32 {
    // 叠加上限由物品配置决定，库存逻辑只执行规则。
    return config.item(itemType).limit;
}

pub fn reset(self: *Self) void {
    self.* = .{};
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

pub const BuyError = error{ NotEnoughGold, BagFull };

pub fn buy(self: *Self, entry: config.ShopEntry) BuyError!void {
    if (self.gold < entry.price) return error.NotEnoughGold;
    if (!self.bag.addAll(entry.item, 1)) return error.BagFull;
    self.gold -= entry.price;
}

pub const SellError = error{ NotForSale, MissingItem, GoldOverflow };

/// 返回按全局回收价出售该槽位一件物品后的余额。
pub fn previewSell(self: *const Self, index: usize, item: ItemEnum) SellError!u32 {
    const price = config.sellPrice(item) orelse return error.NotForSale;
    const stack = self.bag.get(index) orelse return error.MissingItem;
    if (stack.item != item or stack.count == 0) return error.MissingItem;
    return std.math.add(u32, self.gold, price) catch error.GoldOverflow;
}

pub fn sell(self: *Self, index: usize, item: ItemEnum) SellError!void {
    const balance = try self.previewSell(index, item);
    std.debug.assert(self.bag.subAt(index, 1));
    self.gold = balance;
}

pub fn useAt(self: *Self, index: usize) Use {
    const slot = self.bag.get(index) orelse return .none;
    const product = config.item(slot.item).product orelse return .none;
    if (!self.bag.useAt(index, product)) return .full;
    return .{ .item = product };
}
