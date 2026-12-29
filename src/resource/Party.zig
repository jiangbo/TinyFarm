const std = @import("std");

const config = @import("../config.zig");

const ItemId = config.Item.Id;
const Part = config.Equipment.Part;
const Self = @This();

pub const defaultMaxActive: u8 = 4;
pub const maxSlots: u8 = 4;
pub const ActorId = config.Actor.Id;

pub const Member = struct {
    hp: i32 = 1,
    mp: i32 = 0,
    totalExp: u32 = 0,
    equipment: std.EnumArray(Part, ?ItemId) = .initFill(null),

    fn statsAt(self: *const Member, id: ActorId, level: u16) config.Stats {
        const actor = config.Actor.get(id);
        const fields = comptime std.meta.fieldNames(config.Stats);
        var stats = actor.statsAt(level);
        for (self.equipment.values) |item| {
            const itemId = item orelse continue;
            const bonuses = config.Item.get(itemId).equipment.?.bonuses;
            inline for (fields) |name| {
                @field(stats, name) += @field(bonuses, name);
            }
        }
        inline for (fields) |name| {
            const value = &@field(stats, name);
            value.* = @max(1, value.*);
        }
        return stats;
    }

    fn clampHpMp(self: *Member, stats: config.Stats) void {
        self.hp = std.math.clamp(self.hp, 0, stats.mhp);
        self.mp = std.math.clamp(self.mp, 0, stats.mmp);
    }
};

pub const Record = struct {
    maxActive: u8 = defaultMaxActive,
    recruited: std.EnumSet(ActorId) = .initOne(.player),
    active: [maxSlots]ActorId = @splat(.player),
    activeCount: u8 = 1,
    members: std.EnumArray(ActorId, Member) = .initFill(.{}),
};

/// 缓存队员的等级进度和含装备加成的战斗属性，读档时根据 Record 重新计算。
pub const Status = struct {
    progress: config.Actor.Progress,
    stats: config.Stats,
};

record: Record,
status: std.EnumArray(ActorId, Status),

pub fn init() Self {
    var party: Self = .{ .record = .{}, .status = undefined };
    for (std.enums.values(ActorId)) |id| party.initMember(id);
    return party;
}

fn initMember(self: *Self, id: ActorId) void {
    const actor = config.Actor.get(id);
    const progress = actor.initialProgress();
    const class = config.Class.get(actor.class);
    const memberState = self.record.members.getPtr(id);
    memberState.* = .{ .totalExp = class.expForLevel(progress.level) };
    const stats = memberState.statsAt(id, progress.level);
    self.status.set(id, .{ .progress = progress, .stats = stats });
    memberState.hp = stats.mhp;
    memberState.mp = stats.mmp;
}

pub fn reset(self: *Self) void {
    self.* = .init();
}

pub fn activeMembers(self: *const Self) []const ActorId {
    return self.record.active[0..self.record.activeCount];
}

pub fn isRecruited(self: *const Self, id: ActorId) bool {
    return self.record.recruited.contains(id);
}

pub fn recruit(self: *Self, id: ActorId) bool {
    if (self.record.recruited.contains(id)) return false;
    self.record.recruited.insert(id);
    if (self.record.activeCount < self.record.maxActive) {
        self.record.active[self.record.activeCount] = id;
        self.record.activeCount += 1;
    }
    self.initMember(id);
    return true;
}

pub fn member(self: *const Self, id: ActorId) Member {
    return self.record.members.get(id);
}

pub fn takeDamage(self: *Self, id: ActorId, damage: i32) void {
    std.debug.assert(damage >= 0);
    const target = self.record.members.getPtr(id);
    target.hp = @max(0, target.hp - damage);
}

pub fn recoverHp(self: *Self, id: ActorId, amount: i32) void {
    std.debug.assert(amount >= 0);
    const target = self.record.members.getPtr(id);
    target.hp = @min(self.status.get(id).stats.mhp, target.hp + amount);
}

pub fn spendMp(self: *Self, id: ActorId, cost: i32) bool {
    std.debug.assert(cost >= 0);
    const actor = self.record.members.getPtr(id);
    if (actor.mp < cost) return false;
    actor.mp -= cost;
    return true;
}

pub fn restPercent(hours: u8) u8 {
    return if (hours >= 10) 100 else hours * 10;
}

fn recovered(current: i32, limit: i32, percent: i32) i32 {
    // 按整个休息时段向上取整一次。
    const gain = @divTrunc(limit * percent + 99, 100);
    return @min(current + gain, limit);
}

pub fn previewRest(self: *const Self, id: ActorId, hours: u8) Member {
    const stats = self.status.get(id).stats;
    const percent = restPercent(hours);
    var result = self.member(id);
    result.hp = recovered(result.hp, stats.mhp, percent);
    result.mp = recovered(result.mp, stats.mmp, percent);
    return result;
}

pub fn rest(self: *Self, hours: u8) void {
    for (self.activeMembers()) |id| {
        self.record.members.set(id, self.previewRest(id, hours));
    }
}

pub fn setEquipment(self: *Self, id: ActorId, part: Part, item: ?ItemId) void {
    std.debug.assert(self.isRecruited(id));
    if (item) |value| std.debug.assert(config.Item.canEquip(value, id, part));
    const memberState = self.record.members.getPtr(id);
    memberState.equipment.set(part, item);
    const current = self.status.getPtr(id);
    current.stats = memberState.statsAt(id, current.progress.level);
    memberState.clampHpMp(current.stats);
}

pub fn gainExp(self: *Self, id: ActorId, amount: u32) void {
    const actor = config.Actor.get(id);
    const current = self.status.getPtr(id);
    const progress = &current.progress;
    if (progress.level == actor.maxLevel) return;

    const memberState = self.record.members.getPtr(id);
    memberState.totalExp +|= amount;
    if (memberState.totalExp < progress.nextLevelExp) return;

    memberState.totalExp = progress.advance(actor, memberState.totalExp);

    const old = current.stats;
    const stats = memberState.statsAt(id, progress.level);
    current.stats = stats;

    const hpGain = @max(0, stats.mhp - old.mhp);
    const mpGain = @max(0, stats.mmp - old.mmp);
    memberState.hp = @min(stats.mhp, memberState.hp + hpGain);
    memberState.mp = @min(stats.mmp, memberState.mp + mpGain);
}

pub fn restore(self: *Self, saved: Record) void {
    self.record = saved;
    const record = &self.record;
    record.maxActive = std.math.clamp(record.maxActive, 1, maxSlots);
    record.recruited.insert(.player);

    var seen: std.EnumSet(ActorId) = .empty;
    var count: u8 = 0;
    const rawCount = @min(record.activeCount, record.maxActive);
    for (record.active[0..rawCount]) |id| {
        if (!record.recruited.contains(id) or seen.contains(id)) continue;
        seen.insert(id);
        record.active[count] = id;
        count += 1;
    }
    if (count == 0) {
        record.active[0] = .player;
        count = 1;
    }
    record.activeCount = count;

    for (std.enums.values(ActorId)) |id| {
        const actor = config.Actor.get(id);
        const class = config.Class.get(actor.class);
        const savedMember = record.members.getPtr(id);
        var progress = actor.initialProgress();
        const minExp = class.expForLevel(progress.level);
        const totalExp = @max(minExp, savedMember.totalExp);
        savedMember.totalExp = progress.advance(actor, totalExp);
        for (std.enums.values(Part)) |part| {
            const item = savedMember.equipment.getPtr(part);
            const value = item.* orelse continue;
            if (!config.Item.canEquip(value, id, part)) item.* = null;
        }
        const stats = savedMember.statsAt(id, progress.level);
        self.status.set(id, .{ .progress = progress, .stats = stats });
        savedMember.clampHpMp(stats);
    }
}
