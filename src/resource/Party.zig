const std = @import("std");

const config = @import("../config.zig");

const Self = @This();

pub const defaultMaxActive: u8 = 4;
pub const maxSlots: u8 = 4;
pub const ActorId = config.Actor.Id;

pub const Member = struct {
    hp: i32 = 1,
    mp: i32 = 0,
    totalExp: u32 = 0,
};

pub const Record = struct {
    maxActive: u8 = defaultMaxActive,
    recruited: std.EnumSet(ActorId) = .initOne(.player),
    active: [maxSlots]ActorId = @splat(.player),
    activeCount: u8 = 1,
    members: std.EnumArray(ActorId, Member) = .initFill(.{}),
};

pub const Stats = struct {
    progress: config.Actor.Progress,
    params: config.Class.Params,
};

record: Record,
stats: std.EnumArray(ActorId, Stats),

pub fn init() Self {
    var party: Self = .{ .record = .{}, .stats = undefined };
    for (std.enums.values(ActorId)) |id| party.initMember(id);
    return party;
}

fn initMember(self: *Self, id: ActorId) void {
    const actor = config.Actor.get(id);
    const progress = actor.initialProgress();
    const params = actor.paramsAt(progress.level);
    self.stats.set(id, .{ .progress = progress, .params = params });
    const class = config.Class.get(actor.class);
    self.record.members.set(id, .{
        .hp = params.mhp,
        .mp = params.mmp,
        .totalExp = class.expForLevel(progress.level),
    });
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

pub fn gainExp(self: *Self, id: ActorId, amount: u32) void {
    const actor = config.Actor.get(id);
    const current = self.stats.getPtr(id);
    const progress = &current.progress;
    if (progress.level == actor.maxLevel) return;

    const memberState = self.record.members.getPtr(id);
    memberState.totalExp +|= amount;
    if (memberState.totalExp < progress.nextLevelExp) return;

    memberState.totalExp = progress.advance(actor, memberState.totalExp);

    const old = current.params;
    const params = actor.paramsAt(progress.level);
    current.params = params;

    const hpGain = @max(0, params.mhp - old.mhp);
    const mpGain = @max(0, params.mmp - old.mmp);
    memberState.hp = @min(params.mhp, memberState.hp + hpGain);
    memberState.mp = @min(params.mmp, memberState.mp + mpGain);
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
        const params = actor.paramsAt(progress.level);
        self.stats.set(id, .{ .progress = progress, .params = params });
        savedMember.hp = std.math.clamp(savedMember.hp, 0, params.mhp);
        savedMember.mp = std.math.clamp(savedMember.mp, 0, params.mmp);
    }
}
