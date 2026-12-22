const std = @import("std");
const zhu = @import("zhu");

const config = @import("../config.zig");

const ItemId = config.Item.Id;
pub const capacity = 40;
pub const Bag = zhu.extend.slot.BagT(ItemId, capacity, stackLimit, .{
    .hotbar = 10,
    .autoBind = true,
    .mergeOnSort = false,
});
const Self = @This();

pub const Stack = Bag.Stack;
pub const Use = union(enum) { none, full, item: Stack };

bag: Bag = .{},
gold: u32 = 0,

fn stackLimit(itemId: ItemId) u32 {
    // 叠加上限由物品配置决定，库存逻辑只执行规则。
    return config.Item.get(itemId).limit;
}

pub fn reset(self: *Self) void {
    self.* = .{};
}

pub fn add(self: *Self, itemId: ItemId, count: u32) u32 {
    return self.bag.add(itemId, count);
}

pub fn active(self: *const Self) ?ItemId {
    return self.bag.active();
}

pub fn use(self: *Self, itemId: ItemId, count: u32) bool {
    std.debug.assert(count > 0);
    return self.bag.subAll(itemId, count);
}

pub const BuyError = error{ NotEnoughGold, BagFull };

pub fn buy(self: *Self, entry: config.Shop.Entry, count: u32) BuyError!void {
    std.debug.assert(count > 0);
    const total = @as(u64, entry.price) * count;
    if (self.gold < total) return error.NotEnoughGold;
    if (!self.bag.addAll(entry.item, count)) return error.BagFull;
    self.gold -= @intCast(total);
}

pub const SellError = error{ NotForSale, MissingItem, GoldOverflow };

/// 按当前回收价预览指定槽位成交后的余额。
pub fn previewSell(
    self: *const Self,
    index: usize,
    item: ItemId,
    count: u32,
) SellError!u32 {
    std.debug.assert(count > 0);
    const price = config.Shop.sellPrice(item) orelse return error.NotForSale;
    const stack = self.bag.get(index) orelse return error.MissingItem;
    if (stack.item != item or stack.count < count) return error.MissingItem;
    const income = std.math.mul(u32, price, count) catch return error.GoldOverflow;
    return std.math.add(u32, self.gold, income) catch error.GoldOverflow;
}

pub fn sell(self: *Self, index: usize, item: ItemId, count: u32) SellError!void {
    const balance = try self.previewSell(index, item, count);
    std.debug.assert(self.bag.subAt(index, count));
    self.gold = balance;
}

pub fn useAt(self: *Self, index: usize) Use {
    const slot = self.bag.get(index) orelse return .none;
    const product = config.Item.get(slot.item).product orelse return .none;
    if (!self.bag.useAt(index, product)) return .full;
    return .{ .item = product };
}

pub fn sort(self: *Self) void {
    self.bag.sort(before);
}

fn before(left: Stack, right: Stack) bool {
    const x = config.Item.get(left.item);
    const y = config.Item.get(right.item);
    if (x.category != y.category) return rank(x.category) < rank(y.category);
    return std.mem.lessThan(u8, @tagName(x.name), @tagName(y.name));
}

fn rank(category: zhu.i18n.Name) u8 {
    return switch (category) {
        .@"item.category.tool" => 0,
        .@"item.category.seed" => 1,
        .@"item.category.consumable" => 2,
        .@"item.category.crop" => 3,
        .@"item.category.material" => 4,
        .@"item.category.equipment" => 5,
        else => 6,
    };
}
