const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const resource = @import("../resource.zig");

const World = ecs.World;
const Troop = config.Troop;
const Skill = config.Skill;
const Statuses = std.EnumSet(Skill.Status);
const Party = resource.Party;
const ActorId = Party.ActorId;
const Avatar = resource.Avatar;
const Inventory = resource.Inventory;
const Self = @This();
pub const Side = enum {
    enemy,
    party,

    fn opponent(self: Side) Side {
        return if (self == .party) .enemy else .party;
    }
};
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
monsters: [maxMonsters]struct {
    hp: i32,
    mp: i32,
    statuses: Statuses = .{},
} = undefined,
partyStatuses: [Party.maxSlots]Statuses = @splat(.{}),
avatar: Avatar,
party: *Party,
inventory: *Inventory,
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
        const memberStats = party.status.get(id).stats;
        self.turnOrder[i] = .{
            .side = .party,
            .index = i,
            .agi = memberStats.agi,
        };
    }

    // 先填入队员再填入敌人，稳定排序使同敏捷单位保持入场顺序。
    const enemyStats = troop.enemy().stats;
    for (0..troop.count()) |i| {
        self.monsters[i] = .{ .hp = enemyStats.mhp, .mp = enemyStats.mmp };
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

pub fn unitCount(self: *const Self, side: Side) usize {
    return switch (side) {
        .party => self.party.activeMembers().len,
        .enemy => self.enemyTroop.count(),
    };
}

pub fn hp(self: *const Self, side: Side, index: usize) i32 {
    return switch (side) {
        .enemy => self.monsters[index].hp,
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
        // 教程按最短持续轮数结算，眩晕和中毒都在下一轮开始时解除。
        self.partyStatuses = @splat(.{});
        for (self.monsters[0..self.enemyTroop.count()]) |*monster| {
            monster.statuses = .{};
        }
    }
}

pub fn attack(self: *Self, target: usize) void {
    const actor = self.turnOrder[self.currentTurn];
    const side = actor.side.opponent();
    std.debug.assert(target < self.unitCount(side) and self.hp(side, target) > 0);
    const damage = @max(1, self.stats(actor.side, actor.index).atk);
    self.dealDamage(side, target, damage);
}

pub fn enemyAction(self: *Self) void {
    const turn = self.turnOrder[self.currentTurn];
    std.debug.assert(turn.side == .enemy);
    const mp = self.monsters[turn.index].mp;
    var best: ?config.Enemy.Action = null;
    for (self.enemyTroop.enemy().actions) |action| {
        const skill = Skill.get(action.skill);
        std.debug.assert(skill.scope == .oneEnemy);
        if (mp < skill.mpCost) continue;
        if (best == null or action.rating > best.?.rating) best = action;
    }

    var targets: [Party.maxSlots]usize = undefined;
    var count: usize = 0;
    for (self.party.activeMembers(), 0..) |id, i| {
        if (self.party.member(id).hp <= 0) continue;
        targets[count] = i;
        count += 1;
    }
    const target = targets[zhu.random.int(usize, 0, count)];
    if (best) |action| {
        const applied = self.useSkill(action.skill, target);
        std.debug.assert(applied);
    } else {
        self.attack(target);
    }
}

fn dealDamage(self: *Self, side: Side, target: usize, damage: i32) void {
    if (damage <= 0) return;
    if (side == .enemy) {
        const monster = &self.monsters[target];
        monster.hp = @max(0, monster.hp - damage);
        return;
    }
    const id = self.party.activeMembers()[target];
    var amount = damage;
    if (self.guarding.contains(id)) amount = @max(1, @divTrunc(damage, 2));
    self.party.takeDamage(id, amount);
}

fn stats(self: *const Self, side: Side, index: usize) config.Stats {
    return switch (side) {
        .party => self.party.status.get(self.party.activeMembers()[index]).stats,
        .enemy => self.enemyTroop.enemy().stats,
    };
}

pub fn useSkill(self: *Self, id: Skill.Id, target: usize) bool {
    const actor = self.turnOrder[self.currentTurn];
    const skill = Skill.get(id);
    const side: Side = switch (skill.scope) {
        .oneAlly => actor.side,
        .oneEnemy => actor.side.opponent(),
    };
    if (target >= self.unitCount(side) or self.hp(side, target) <= 0) return false;

    if (self.actingMemberId()) |member| {
        if (!self.party.spendMp(member, skill.mpCost)) return false;
    } else {
        const monster = &self.monsters[actor.index];
        if (monster.mp < skill.mpCost) return false;
        monster.mp -= skill.mpCost;
    }

    const source = self.stats(actor.side, actor.index);
    const dest = self.stats(side, target);
    switch (skill.effect) {
        .physical => self.dealDamage(side, target, source.atk * 4 - dest.def * 2),
        .magical => |bonus| {
            const damage = source.mat * 3 + bonus - dest.mdf * 2;
            self.dealDamage(side, target, damage);
        },
        .heal => {
            const amount = source.mat * 2 + 40;
            switch (side) {
                .party => {
                    const member = self.party.activeMembers()[target];
                    self.party.recoverHp(member, amount);
                },
                .enemy => {
                    const monster = &self.monsters[target];
                    monster.hp = @min(dest.mhp, monster.hp + amount);
                },
            }
        },
        .none => {},
    }
    if (skill.addStatus) |effect| {
        if (zhu.random.intMost(u8, 1, 100) <= effect.chancePercent) {
            const statuses = switch (side) {
                .party => &self.partyStatuses[target],
                .enemy => &self.monsters[target].statuses,
            };
            statuses.insert(effect.status);
        }
    }
    return true;
}

pub fn useItem(self: *Self, id: config.Item.Id, target: usize) bool {
    const use = config.Item.get(id).battleUse orelse return false;
    std.debug.assert(use.scope == .oneAlly);
    const members = self.party.activeMembers();
    if (target >= members.len) return false;
    const member = members[target];
    if (self.party.member(member).hp <= 0) return false;
    if (!self.inventory.use(id, 1)) return false;
    self.party.recoverHp(member, @intCast(use.recoverHp));
    return true;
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
