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

pub const Action = union(enum) {
    attack: usize,
    skill: struct { id: config.Skill.Id, target: usize },
    item: struct { id: config.Item.Id, target: usize },
    guard,
    escape,
};

pub const NextTurn = union(Outcome) {
    ongoing: usize,
    victory,
    defeat,
    escaped,
};

pub const Result = struct {
    action: Action,
    target: ?Target = null,
    // 行动结算时确定下一位行动者或结局，动画结束后再推进战斗。
    next: NextTurn,

    pub const Target = struct {
        side: Side,
        index: usize,
        hpChange: i32 = 0,
        addedStatus: ?Skill.Status = null,
    };
};

pub const Rewards = struct {
    gold: u32,
    exp: u32,
    drops: std.EnumArray(config.Item.Id, u32) = .initFill(0),
    party: Party,

    pub fn levelUp(self: *const Rewards, before: *const Party, id: ActorId) ?LevelUp {
        const old = before.status.get(id);
        const new = self.party.status.get(id);
        if (new.progress.level == old.progress.level) return null;
        return .{
            .level = new.progress.level,
            .hp = new.stats.mhp - old.stats.mhp,
            .mp = new.stats.mmp - old.stats.mmp,
        };
    }

    const LevelUp = struct {
        level: u16,
        hp: i32,
        mp: i32,

        pub fn stats(self: LevelUp, buf: []u8) []const u8 {
            if (self.hp > 0 and self.mp > 0) {
                return zhu.format(buf, "HP +{d} MP +{d}", .{ self.hp, self.mp });
            }
            if (self.hp > 0) return zhu.format(buf, "HP +{d}", .{self.hp});
            if (self.mp > 0) return zhu.format(buf, "MP +{d}", .{self.mp});
            return "";
        }
    };
};

// 胜利时敌群已全灭。只抽取一次掉落，在队伍副本上预览升级，确认后写回。
pub fn victoryRewards(self: *const Self) Rewards {
    std.debug.assert(self.outcome == .victory);
    const enemy = self.enemyTroop.enemy();
    const count: u32 = @intCast(self.enemyTroop.count());
    var rewards: Rewards = .{
        .gold = enemy.gold *| count,
        .exp = enemy.exp *| count,
        .party = self.party.*,
    };
    for (0..count) |_| {
        for (enemy.drops) |drop| {
            if (zhu.random.float(0, 1) < drop.chance) {
                rewards.drops.getPtr(drop.item).* += 1;
            }
        }
    }
    // Party 在招募和读档时保证参战名单中的角色唯一，包括已倒下的队员。
    for (self.party.activeMembers()) |id| rewards.party.gainExp(id, rewards.exp);
    return rewards;
}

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
    const party = world.getResourcePtr(Party);
    const active = party.activeMembers();
    var self: Self = .{
        .enemyTroop = troop,
        .avatar = world.getResource(Avatar),
        .party = party,
        .inventory = world.getResourcePtr(Inventory),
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
    const first = self.selectTurn(0);
    self.outcome = first;
    if (first == .ongoing) self.currentTurn = first.ongoing;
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
fn selectTurn(self: *const Self, start: usize) NextTurn {
    var first: ?usize = null;
    var next: ?usize = null;
    var alive: std.EnumSet(Side) = .{};
    for (self.order(), 0..) |turn, i| {
        if (self.hp(turn.side, turn.index) <= 0) continue;
        alive.insert(turn.side);
        if (first == null) first = i;
        if (i >= start and next == null) next = i;
    }
    if (!alive.contains(.party)) return .defeat;
    if (!alive.contains(.enemy)) return .victory;
    return .{ .ongoing = next orelse first.? };
}

pub fn resolve(self: *Self, action: Action) ?Result {
    const actor = self.turnOrder[self.currentTurn];
    const start = self.currentTurn + 1;
    var target: Result.Target = switch (action) {
        .attack => |i| .{ .side = actor.side.opponent(), .index = i },
        .skill => |skill| .{
            .side = switch (Skill.get(skill.id).scope) {
                .oneAlly => actor.side,
                .oneEnemy => actor.side.opponent(),
            },
            .index = skill.target,
        },
        .item => |item| .{ .side = .party, .index = item.target },
        .guard => {
            self.guarding.insert(self.actingMemberId().?);
            return .{ .action = action, .next = self.selectTurn(start) };
        },
        .escape => {
            const escaped = zhu.random.intMost(u8, 1, 100) <= 50;
            const next: NextTurn = if (escaped) .escaped else self.selectTurn(start);
            return .{ .action = action, .next = next };
        },
    };
    if (target.index >= self.unitCount(target.side)) return null;
    const before = self.hp(target.side, target.index);
    if (before <= 0) return null;
    switch (action) {
        .attack => {
            const damage = @max(1, self.stats(actor.side, actor.index).atk);
            self.dealDamage(target.side, target.index, damage);
        },
        .skill => |skill| {
            if (!self.useSkill(skill.id, &target)) return null;
        },
        .item => |item| {
            const use = config.Item.get(item.id).battleUse orelse return null;
            std.debug.assert(use.scope == .oneAlly);
            if (!self.inventory.use(item.id, 1)) return null;
            const member = self.party.activeMembers()[target.index];
            self.party.recoverHp(member, @intCast(use.recoverHp));
        },
        .guard, .escape => unreachable,
    }
    target.hpChange = self.hp(target.side, target.index) - before;
    return .{
        .action = action,
        .target = target,
        .next = self.selectTurn(start),
    };
}

pub fn enemyAction(self: *const Self) Action {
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
        return .{ .skill = .{ .id = action.skill, .target = target } };
    }
    return .{ .attack = target };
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

fn useSkill(self: *Self, id: Skill.Id, result: *Result.Target) bool {
    const actor = self.turnOrder[self.currentTurn];
    const skill = Skill.get(id);
    const side = result.side;
    const target = result.index;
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
            result.addedStatus = effect.status;
        }
    }
    return true;
}

pub fn finishAction(self: *Self, result: Result) void {
    std.debug.assert(self.outcome == .ongoing);
    self.outcome = result.next;
    if (result.next != .ongoing) return;
    const previous = self.currentTurn;
    self.currentTurn = result.next.ongoing;
    if (self.currentTurn > previous) return;

    self.round += 1;
    self.guarding = .{};
    // 教程按最短持续轮数结算，眩晕和中毒都在下一轮开始时解除。
    self.partyStatuses = @splat(.{});
    for (self.monsters[0..self.enemyTroop.count()]) |*monster| {
        monster.statuses = .{};
    }
}

pub fn actingMemberId(self: *const Self) ?ActorId {
    if (self.outcome != .ongoing) return null;
    const turn = self.turnOrder[self.currentTurn];
    if (turn.side == .enemy) return null;
    return self.party.activeMembers()[turn.index];
}
