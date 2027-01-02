const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const resource = @import("../resource.zig");

const spawn = @import("spawn.zig");
const Side = spawn.Side;
const World = ecs.World;
const Troop = config.Troop;
const Skill = config.Skill;
const Vitals = spawn.Vitals;
const Party = resource.Party;
const ActorId = Party.ActorId;
const Avatar = resource.Avatar;
const Inventory = resource.Inventory;
const Self = @This();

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
        guarded: bool = false,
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

world: *World,
enemyTroop: Troop,
avatar: Avatar,
party: *Party,
inventory: *Inventory,
turnOrder: [Party.maxSlots + spawn.maxMonsters]Turn = undefined,
currentTurn: usize = 0,
round: u32 = 1,
outcome: Outcome = .ongoing,

pub fn init(world: *World, sceneWorld: *const World, troop: Troop) Self {
    var self: Self = .{
        .world = world,
        .enemyTroop = troop,
        .avatar = sceneWorld.getResource(Avatar),
        .party = sceneWorld.getResourcePtr(Party),
        .inventory = sceneWorld.getResourcePtr(Inventory),
    };

    // 先填入队员再填入敌人，稳定排序使同敏捷单位保持入场顺序。
    var count: usize = 0;
    for ([_]Side{ .party, .enemy }) |side| {
        for (0..self.unitCount(side)) |i| {
            const agi = self.stats(side, i).agi;
            self.turnOrder[count] = .{ .side = side, .index = i, .agi = @max(1, agi) };
            count += 1;
        }
    }
    const turns = self.turnOrder[0..count];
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

pub fn entity(self: *const Self, side: Side, index: usize) ecs.Entity {
    return self.world.getResourcePtr(spawn.Units).get(side, index);
}

pub fn vitals(self: *const Self, side: Side, index: usize) *Vitals {
    return self.world.getPtr(self.entity(side, index), Vitals);
}

fn stats(self: *const Self, side: Side, index: usize) config.Stats {
    return self.world.get(self.entity(side, index), config.Stats);
}

// 同一次遍历检查双方存活情况，优先选择起点之后的单位。
fn selectTurn(self: *const Self, start: usize) NextTurn {
    var first: ?usize = null;
    var next: ?usize = null;
    var alive: std.EnumSet(Side) = .{};
    for (self.order(), 0..) |turn, i| {
        if (self.vitals(turn.side, turn.index).hp <= 0) continue;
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
            self.world.add(self.entity(actor.side, actor.index), spawn.Guarding{});
            return .{ .action = action, .next = self.selectTurn(start) };
        },
        .escape => {
            const escaped = zhu.random.intMost(u8, 1, 100) <= 50;
            const next: NextTurn = if (escaped) .escaped else self.selectTurn(start);
            return .{ .action = action, .next = next };
        },
    };
    if (target.index >= self.unitCount(target.side)) return null;
    const dest = self.vitals(target.side, target.index);
    const before = dest.hp;
    if (before <= 0) return null;
    switch (action) {
        .attack => {
            const damage = @max(1, self.stats(actor.side, actor.index).atk);
            self.dealDamage(&target, damage);
        },
        .skill => |skill| {
            if (!self.useSkill(skill.id, &target)) return null;
        },
        .item => |item| {
            const use = config.Item.get(item.id).battleUse orelse return null;
            std.debug.assert(use.scope == .oneAlly);
            if (!self.inventory.use(item.id, 1)) return null;
            dest.recoverHp(@intCast(use.recoverHp));
        },
        .guard, .escape => unreachable,
    }
    target.hpChange = dest.hp - before;
    return .{
        .action = action,
        .target = target,
        .next = self.selectTurn(start),
    };
}

pub fn enemyAction(self: *const Self) Action {
    const turn = self.turnOrder[self.currentTurn];
    std.debug.assert(turn.side == .enemy);
    const mp = self.vitals(turn.side, turn.index).mp;
    var best: ?config.Enemy.Action = null;
    for (self.enemyTroop.enemy().actions) |action| {
        const skill = Skill.get(action.skill);
        std.debug.assert(skill.scope == .oneEnemy);
        if (mp < skill.mpCost) continue;
        if (best == null or action.rating > best.?.rating) best = action;
    }

    var targets: [Party.maxSlots]usize = undefined;
    var count: usize = 0;
    for (0..self.unitCount(.party)) |i| {
        if (self.vitals(.party, i).hp <= 0) continue;
        targets[count] = i;
        count += 1;
    }
    const target = targets[zhu.random.int(usize, 0, count)];
    if (best) |action| {
        return .{ .skill = .{ .id = action.skill, .target = target } };
    }
    return .{ .attack = target };
}

fn dealDamage(self: *Self, target: *Result.Target, damage: i32) void {
    if (damage <= 0) return;
    const entityId = self.entity(target.side, target.index);
    target.guarded = self.world.has(entityId, spawn.Guarding);
    const amount = if (target.guarded) @max(1, @divTrunc(damage, 2)) else damage;
    const dest = self.world.getPtr(entityId, Vitals);
    dest.hp = @max(0, dest.hp - amount);
}

fn useSkill(self: *Self, id: Skill.Id, result: *Result.Target) bool {
    const actor = self.turnOrder[self.currentTurn];
    const skill = Skill.get(id);
    const caster = self.vitals(actor.side, actor.index);
    std.debug.assert(skill.mpCost >= 0);
    if (caster.mp < skill.mpCost) return false;
    caster.mp -= skill.mpCost;

    const source = self.stats(actor.side, actor.index);
    switch (skill.effect) {
        .physical => {
            const dest = self.stats(result.side, result.index);
            self.dealDamage(result, source.atk * 4 - dest.def * 2);
        },
        .magical => |bonus| {
            const dest = self.stats(result.side, result.index);
            const damage = source.mat * 3 + bonus - dest.mdf * 2;
            self.dealDamage(result, damage);
        },
        .heal => {
            const target = self.vitals(result.side, result.index);
            target.recoverHp(source.mat * 2 + 40);
        },
        .none => {},
    }
    if (skill.addStatus) |effect| {
        if (zhu.random.intMost(u8, 1, 100) <= effect.chancePercent) {
            result.addedStatus = effect.status;
        }
    }
    return true;
}

pub fn finishAction(self: *Self, result: Result) void {
    std.debug.assert(self.outcome == .ongoing);
    self.outcome = result.next;
    const previous = self.currentTurn;
    switch (result.next) {
        .ongoing => |next| self.currentTurn = next,
        .defeat => return, // 复活时回满 HP 和 MP。
        .victory, .escaped => {
            // 胜利时须在预览升级前写回战斗消耗。
            const components = .{ ActorId, Vitals };
            var query = self.world.query(components);
            while (query.next()) |row| {
                const id, const member = row.gets(components);
                self.party.setVitals(id, member.hp, member.mp);
            }
            return;
        },
    }
    if (self.currentTurn > previous) return;

    self.round += 1;
    self.world.clear(spawn.Guarding);
}

pub fn actingMember(self: *const Self) ?ecs.Entity {
    if (self.outcome != .ongoing) return null;
    const turn = self.turnOrder[self.currentTurn];
    if (turn.side == .enemy) return null;
    return self.entity(turn.side, turn.index);
}

pub fn actingMemberId(self: *const Self) ?ActorId {
    const member = self.actingMember() orelse return null;
    return self.world.get(member, ActorId);
}
