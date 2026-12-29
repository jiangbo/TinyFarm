const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const resource = @import("../resource.zig");

const World = ecs.World;
const Troop = config.Troop;
const Party = resource.Party;
const ActorId = Party.ActorId;
const Avatar = resource.Avatar;
const Inventory = resource.Inventory;
const Self = @This();
pub const Side = enum { enemy, party };
pub const Outcome = enum { ongoing, victory, defeat, escaped };

const Turn = struct {
    side: Side,
    index: usize,
    agi: i32,

    fn faster(_: void, a: Turn, b: Turn) bool {
        return a.agi > b.agi;
    }
};

pub const maxMonsters = blk: {
    var count: usize = 0;
    for (std.enums.values(Troop)) |troop| count = @max(count, troop.count());
    break :blk count;
};

enemyTroop: Troop,
monsterHp: [maxMonsters]i32 = undefined,
avatar: Avatar,
party: *Party,
inventory: *const Inventory,
turnOrder: [Party.maxSlots + maxMonsters]Turn = undefined,
currentTurn: usize = 0,
round: u32 = 1,
guarding: std.EnumSet(ActorId) = .{},
outcome: Outcome = .ongoing,

pub fn init(world: *const World, troop: Troop) Self {
    const party = world.getResource(Party);
    const active = party.activeMembers();
    var self: Self = .{
        .enemyTroop = troop,
        .avatar = world.getResource(Avatar).*,
        .party = party,
        .inventory = world.getResource(Inventory),
    };
    for (active, 0..) |id, i| {
        const stats = party.status.get(id).stats;
        self.turnOrder[i] = .{
            .side = .party,
            .index = i,
            .agi = stats.agi,
        };
    }

    // 先填入队员再填入敌人，稳定排序使同敏捷单位保持入场顺序。
    const enemyStats = troop.enemy().stats;
    for (0..troop.count()) |i| {
        self.monsterHp[i] = enemyStats.mhp;
        self.turnOrder[active.len + i] = .{
            .side = .enemy,
            .index = i,
            .agi = @max(1, enemyStats.agi),
        };
    }
    const turns = self.turnOrder[0 .. active.len + troop.count()];
    std.mem.sort(Turn, turns, {}, Turn.faster);
    self.selectTurn(0);
    return self;
}

pub fn order(self: *const Self) []const Turn {
    const count = self.party.activeMembers().len + self.enemyTroop.count();
    return self.turnOrder[0..count];
}

pub fn hp(self: *const Self, side: Side, index: usize) i32 {
    return switch (side) {
        .enemy => self.monsterHp[index],
        .party => self.party.member(self.party.activeMembers()[index]).hp,
    };
}

// 同一次遍历检查双方存活情况，优先选择起点之后的单位。
fn selectTurn(self: *Self, start: usize) void {
    var first: ?usize = null;
    var next: ?usize = null;
    var alive: std.EnumSet(Side) = .{};
    for (self.order(), 0..) |turn, i| {
        if (self.hp(turn.side, turn.index) <= 0) continue;
        alive.insert(turn.side);
        if (first == null) first = i;
        if (i >= start and next == null) next = i;
    }
    if (!alive.contains(.party)) {
        self.outcome = .defeat;
    } else if (!alive.contains(.enemy)) {
        self.outcome = .victory;
    } else if (next) |index| {
        self.currentTurn = index;
    } else {
        self.currentTurn = first.?;
        self.round += 1;
        self.guarding = .{};
    }
}

pub fn playerAttack(self: *Self, target: usize) void {
    const id = self.actingMemberId().?;
    std.debug.assert(target < self.enemyTroop.count());
    const health = &self.monsterHp[target];
    std.debug.assert(health.* > 0);
    const damage = @max(1, self.party.status.get(id).stats.atk);
    health.* = @max(0, health.* - damage);
}

pub fn enemyAttack(self: *Self) void {
    std.debug.assert(self.turnOrder[self.currentTurn].side == .enemy);
    var targets: [Party.maxSlots]ActorId = undefined;
    var count: usize = 0;
    for (self.party.activeMembers()) |id| {
        if (self.party.member(id).hp <= 0) continue;
        targets[count] = id;
        count += 1;
    }
    const target = targets[zhu.random.int(usize, 0, count)];
    const attack = self.enemyTroop.enemy().stats.atk;
    const defense = self.party.status.get(target).stats.def;
    const formula = config.Skill.get(.attack).physical.?;
    const base = attack * formula.atkFactor - defense * formula.defFactor;
    if (base <= 0) return;

    var damage = base;
    if (self.guarding.contains(target)) damage = @max(1, @divTrunc(base, 2));
    self.party.takeDamage(target, damage);
}

pub fn advanceTurn(self: *Self) void {
    std.debug.assert(self.outcome == .ongoing);
    self.selectTurn(self.currentTurn + 1);
}

pub fn actingMemberId(self: *const Self) ?ActorId {
    if (self.outcome != .ongoing) return null;
    const turn = self.turnOrder[self.currentTurn];
    if (turn.side == .enemy) return null;
    return self.party.activeMembers()[turn.index];
}
