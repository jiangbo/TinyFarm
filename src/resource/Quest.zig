const std = @import("std");

const config = @import("../config.zig");
const Inventory = @import("Inventory.zig");

const Self = @This();

pub const Id = config.Quest.Id;
pub const Status = enum { available, active, ready, completed };
pub const Entry = struct {
    status: Status = .available,
    progress: u32 = 0,
};
pub const CompleteError = error{ NotReady, BagFull, GoldOverflow };

entries: std.EnumArray(Id, Entry) = .initFill(.{}),

pub fn reset(self: *Self) void {
    self.* = .{};
}

pub fn get(self: *const Self, id: Id) Entry {
    return self.entries.get(id);
}

pub fn status(self: *const Self, id: Id) Status {
    return self.entries.get(id).status;
}

pub fn accept(self: *Self, id: Id) bool {
    const entry = self.entries.getPtr(id);
    if (entry.status != .available) return false;
    entry.* = .{ .status = .active, .progress = 0 };
    return true;
}

pub fn recordDefeat(self: *Self, enemy: config.Enemy.Id, count: u32) void {
    if (count == 0) return;
    for (std.enums.values(Id)) |id| {
        const entry = self.entries.getPtr(id);
        if (entry.status != .active) continue;
        switch (config.Quest.get(id).objective) {
            .defeat => |target| {
                if (target.enemy != enemy) continue;
                entry.progress = @min(target.count, entry.progress +| count);
                if (entry.progress >= target.count) entry.status = .ready;
            },
        }
    }
}

pub fn complete(self: *Self, id: Id, inv: *Inventory) CompleteError!void {
    const entry = self.entries.getPtr(id);
    if (entry.status != .ready) return error.NotReady;

    const reward = config.Quest.get(id).reward;
    const nextGold = std.math.add(u32, inv.gold, reward.gold) catch
        return error.GoldOverflow;

    var bag = inv.bag;
    for (reward.items) |stack| {
        if (!bag.addAll(stack.item, stack.count)) return error.BagFull;
    }

    inv.bag = bag;
    inv.gold = nextGold;
    entry.status = .completed;
}
