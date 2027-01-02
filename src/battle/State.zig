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
    ongoing: struct { actor: ecs.Entity, newRound: bool },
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

world: *World,
enemyTroop: Troop,
party: *Party,
pending: ?Result = null,
outcome: Outcome = .ongoing,

pub fn init(world: *World, sceneWorld: *const World, troop: Troop) Self {
    var self: Self = .{
        .world = world,
        .enemyTroop = troop,
        .party = sceneWorld.getResourcePtr(Party),
    };

    const first = self.selectTurn(null);
    self.outcome = first;
    if (first == .ongoing) world.setCurrent(first.ongoing.actor, spawn.Turn);
    return self;
}

pub fn currentActor(self: *const Self) ecs.Entity {
    return self.world.current(spawn.Turn).?;
}

pub fn sideOf(self: *const Self, unit: ecs.Entity) Side {
    return if (self.world.has(unit, spawn.Enemy)) .enemy else .party;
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

// 入场从队首选人，之后从当前行动者的下一位开始。
fn selectTurn(self: *const Self, after: ?ecs.Entity) NextTurn {
    var first: ?ecs.Entity = null;
    var next: ?ecs.Entity = null;
    var passed = after == null;
    var alive: std.EnumSet(Side) = .{};
    const order, _ = self.world.slice(spawn.Turn);
    for (order) |unit| {
        if (self.world.get(unit, Vitals).hp > 0) {
            alive.insert(self.sideOf(unit));
            if (first == null) first = unit;
            if (passed and next == null) next = unit;
        }
        if (unit == after) passed = true;
    }
    if (!alive.contains(.party)) return .defeat;
    if (!alive.contains(.enemy)) return .victory;
    return .{ .ongoing = .{
        .actor = next orelse first.?,
        .newRound = next == null,
    } };
}

pub fn resolve(self: *Self, action: Action) ?Result {
    const actor = self.currentActor();
    var target: Result.Target = switch (action) {
        .attack => |i| .{ .side = self.sideOf(actor).opponent(), .index = i },
        .skill => |skill| .{
            .side = switch (Skill.get(skill.id).scope) {
                .oneAlly => self.sideOf(actor),
                .oneEnemy => self.sideOf(actor).opponent(),
            },
            .index = skill.target,
        },
        .item => |item| .{ .side = .party, .index = item.target },
        .guard => {
            self.world.add(actor, spawn.Guarding{});
            return .{ .action = action, .next = self.selectTurn(actor) };
        },
        .escape => {
            const escaped = zhu.random.intMost(u8, 1, 100) <= 50;
            const next: NextTurn = if (escaped) .escaped else self.selectTurn(actor);
            return .{ .action = action, .next = next };
        },
    };
    if (target.index >= self.unitCount(target.side)) return null;
    const targetEntity = self.entity(target.side, target.index);
    const dest = self.world.getPtr(targetEntity, Vitals);
    const before = dest.hp;
    if (before <= 0) return null;
    switch (action) {
        .attack => {
            const damage = @max(1, self.world.get(actor, config.Stats).atk);
            self.dealDamage(&target, damage);
        },
        .skill => |skill| {
            if (!self.useSkill(actor, skill.id, &target)) return null;
        },
        .item => |item| {
            const use = config.Item.get(item.id).battleUse orelse return null;
            std.debug.assert(use.scope == .oneAlly);
            const inventory = self.world.getResource(*resource.Inventory);
            if (!inventory.use(item.id, 1)) return null;
            dest.recoverHp(@intCast(use.recoverHp));
        },
        .guard, .escape => unreachable,
    }
    target.hpChange = dest.hp - before;
    self.world.add(targetEntity, spawn.ActionTarget{});
    return .{
        .action = action,
        .target = target,
        .next = self.selectTurn(actor),
    };
}

pub fn enemyAction(self: *const Self) Action {
    const actor = self.currentActor();
    const enemy = self.world.get(actor, spawn.Enemy);
    const mp = self.world.get(actor, Vitals).mp;
    var best: ?config.Enemy.Action = null;
    for (config.Enemy.get(enemy.id).actions) |action| {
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

fn useSkill(self: *Self, actor: ecs.Entity, id: Skill.Id, result: *Result.Target) bool {
    const skill = Skill.get(id);
    const caster = self.world.getPtr(actor, Vitals);
    std.debug.assert(skill.mpCost >= 0);
    if (caster.mp < skill.mpCost) return false;
    caster.mp -= skill.mpCost;

    const source = self.world.get(actor, config.Stats);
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

pub fn finishAction(self: *Self) void {
    const result = self.pending.?;
    self.pending = null;
    std.debug.assert(self.outcome == .ongoing);
    self.world.clear(spawn.ActionTarget);
    self.outcome = result.next;
    if (result.next == .ongoing) {
        const next = result.next.ongoing;
        self.world.setCurrent(next.actor, spawn.Turn);
        if (next.newRound) {
            self.world.getResourcePtr(spawn.Round).number += 1;
            self.world.clear(spawn.Guarding);
        }
        return;
    }

    self.world.clearCurrent(spawn.Turn);
    if (self.outcome == .defeat) return; // 复活时回满 HP 和 MP。

    // 逃跑和胜利时写回战斗消耗，胜利时须在预览升级前完成。
    const components = .{ ActorId, Vitals };
    var query = self.world.query(components);
    while (query.next()) |row| {
        const id, const member = row.gets(components);
        self.party.setVitals(id, member.hp, member.mp);
    }
}

pub fn actingMember(self: *const Self) ?ecs.Entity {
    const actor = self.world.current(spawn.Turn) orelse return null;
    return if (self.sideOf(actor) == .party) actor else null;
}

pub fn actingMemberId(self: *const Self) ?ActorId {
    const member = self.actingMember() orelse return null;
    return self.world.get(member, ActorId);
}
