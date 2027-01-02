const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const resource = @import("../resource.zig");

const spawn = @import("spawn.zig");
const Side = spawn.Side;
const World = ecs.World;
const Skill = config.Skill;
const Vitals = spawn.Vitals;
const Party = resource.Party;
const ActorId = Party.ActorId;
const Self = @This();

pub const Outcome = enum { ongoing, victory, defeat, escaped };

pub const Action = union(enum) {
    attack: ecs.Entity,
    skill: struct { id: config.Skill.Id, target: ecs.Entity },
    item: struct { id: config.Item.Id, target: ecs.Entity },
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
        entity: ecs.Entity,
        hpChange: i32 = 0,
        guarded: bool = false,
        addedStatus: ?Skill.Status = null,
    };
};

pub const Rewards = struct {
    gold: u32 = 0,
    exp: u32 = 0,
    drops: std.EnumArray(config.Item.Id, u32) = .initFill(0),
    levelUps: std.EnumArray(ActorId, ?LevelUp) = .initFill(null),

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
    var rewards: Rewards = .{};
    _, const enemies = self.world.slice(spawn.Enemy);
    for (enemies) |identity| {
        const enemy = config.Enemy.get(identity.id);
        rewards.gold +|= enemy.gold;
        rewards.exp +|= enemy.exp;
        for (enemy.drops) |drop| {
            if (zhu.random.float(0, 1) < drop.chance) {
                rewards.drops.getPtr(drop.item).* += 1;
            }
        }
    }
    const party = self.world.getResourcePtr(Party);
    _, const ids = self.world.slice(ActorId);
    for (ids) |id| {
        const old = party.status.get(id);
        party.gainExp(id, rewards.exp);
        const new = party.status.get(id);
        if (new.progress.level == old.progress.level) continue;
        rewards.levelUps.set(id, .{
            .level = new.progress.level,
            .hp = new.stats.mhp - old.stats.mhp,
            .mp = new.stats.mmp - old.stats.mmp,
        });
    }
    return rewards;
}

world: *World,
pending: ?Result = null,
outcome: Outcome = .ongoing,

pub fn init(world: *World) Self {
    var self: Self = .{ .world = world };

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
    const entity = switch (action) {
        .attack => |target| target,
        .skill => |skill| skill.target,
        .item => |item| item.target,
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
    var target: Result.Target = .{ .entity = entity };
    const dest = self.world.getPtr(entity, Vitals);
    const before = dest.hp;
    if (before <= 0) return null;
    switch (action) {
        .attack => {
            std.debug.assert(self.sideOf(actor) != self.sideOf(entity));
            const damage = @max(1, self.world.get(actor, config.Stats).atk);
            self.dealDamage(&target, damage);
        },
        .skill => |skill| {
            if (!self.useSkill(actor, skill.id, &target)) return null;
        },
        .item => |item| {
            std.debug.assert(self.world.has(entity, ActorId));
            const use = config.Item.get(item.id).battleUse orelse return null;
            std.debug.assert(use.scope == .oneAlly);
            const inventory = self.world.getResourcePtr(resource.Inventory);
            if (!inventory.use(item.id, 1)) return null;
            dest.recoverHp(@intCast(use.recoverHp));
        },
        .guard, .escape => unreachable,
    }
    target.hpChange = dest.hp - before;
    self.world.add(entity, spawn.ActionTarget{});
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

    var targets: [Party.maxSlots]ecs.Entity = undefined;
    var count: usize = 0;
    const members, _ = self.world.slice(ActorId);
    for (members) |member| {
        if (self.world.get(member, Vitals).hp <= 0) continue;
        targets[count] = member;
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
    target.guarded = self.world.has(target.entity, spawn.Guarding);
    const amount = if (target.guarded) @max(1, @divTrunc(damage, 2)) else damage;
    const dest = self.world.getPtr(target.entity, Vitals);
    dest.hp = @max(0, dest.hp - amount);
}

fn useSkill(self: *Self, actor: ecs.Entity, id: Skill.Id, result: *Result.Target) bool {
    const skill = Skill.get(id);
    const ally = self.sideOf(actor) == self.sideOf(result.entity);
    std.debug.assert(ally == (skill.scope == .oneAlly));
    const caster = self.world.getPtr(actor, Vitals);
    std.debug.assert(skill.mpCost >= 0);
    if (caster.mp < skill.mpCost) return false;
    caster.mp -= skill.mpCost;

    const source = self.world.get(actor, config.Stats);
    switch (skill.effect) {
        .physical => {
            const dest = self.world.get(result.entity, config.Stats);
            self.dealDamage(result, source.atk * 4 - dest.def * 2);
        },
        .magical => |bonus| {
            const dest = self.world.get(result.entity, config.Stats);
            const damage = source.mat * 3 + bonus - dest.mdf * 2;
            self.dealDamage(result, damage);
        },
        .heal => {
            const target = self.world.getPtr(result.entity, Vitals);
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

    // 先将战后 HP、MP 同步到队伍副本，再计算升级带来的增量。
    const party = self.world.getResourcePtr(Party);
    const components = .{ ActorId, Vitals };
    var query = self.world.query(components);
    while (query.next()) |row| {
        const id, const member = row.gets(components);
        party.setVitals(id, member.hp, member.mp);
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
