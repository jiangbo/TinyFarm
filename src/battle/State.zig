const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const resource = @import("../resource.zig");

const spawn = @import("spawn.zig");
const Side = spawn.Side;
const ActionTarget = spawn.ActionTarget;
const World = ecs.World;
const Skill = config.Skill;
const Vitals = spawn.Vitals;
const Party = resource.Party;
const ActorId = Party.ActorId;

pub const Outcome = enum { ongoing, victory, defeat, escaped };

pub const Phase = union(enum) {
    choose,
    acting: Result,
    victory: Rewards,
    defeat,
    escaped,
};

pub const Action = union(enum) {
    attack: ecs.Entity,
    skill: struct { id: config.Skill.Id, target: ecs.Entity },
    item: struct { id: config.Item.Id, target: ecs.Entity },
    guard,
    escape,

    pub fn target(self: Action) ?ecs.Entity {
        return switch (self) {
            .attack => |entity| entity,
            .skill => |skill| skill.target,
            .item => |item| item.target,
            .guard, .escape => null,
        };
    }
};

pub const NextTurn = union(Outcome) {
    ongoing: struct { actor: ecs.Entity, newRound: bool },
    victory,
    defeat,
    escaped,
};

pub const Result = struct {
    action: Action,
    // 行动结算时确定下一位行动者或结局，动画结束后再推进战斗。
    next: NextTurn,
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
fn victoryRewards(world: *World) Rewards {
    var rewards: Rewards = .{};
    _, const enemies = world.slice(spawn.Enemy);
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
    const party = world.getResourcePtr(Party);
    _, const ids = world.slice(ActorId);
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

pub fn init(world: *World) void {
    const first = selectTurn(world, null);
    std.debug.assert(first == .ongoing);
    world.setCurrent(first.ongoing.actor, spawn.Turn);
    world.addResource(@as(Phase, .choose));
}

pub fn currentActor(world: *const World) ecs.Entity {
    return world.current(spawn.Turn).?;
}

pub fn sideOf(world: *const World, unit: ecs.Entity) Side {
    return if (world.has(unit, spawn.Enemy)) .enemy else .party;
}

// 入场从队首选人，之后从当前行动者的下一位开始。
fn selectTurn(world: *const World, after: ?ecs.Entity) NextTurn {
    var first: ?ecs.Entity = null;
    var next: ?ecs.Entity = null;
    var passed = after == null;
    var alive: std.EnumSet(Side) = .{};
    const order, _ = world.slice(spawn.Turn);
    for (order) |unit| {
        if (world.get(unit, Vitals).hp > 0) {
            alive.insert(sideOf(world, unit));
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

pub fn resolve(world: *World, action: Action) ?Result {
    const actor = currentActor(world);
    if (action == .guard) {
        world.add(actor, spawn.Guarding{});
        return .{ .action = action, .next = selectTurn(world, actor) };
    }
    if (action == .escape) {
        const escaped = zhu.random.intMost(u8, 1, 100) <= 50;
        const next: NextTurn = if (escaped) .escaped else selectTurn(world, actor);
        return .{ .action = action, .next = next };
    }

    const entity = action.target().?;
    var target: ActionTarget = .{};
    const dest = world.getPtr(entity, Vitals);
    const before = dest.hp;
    if (before <= 0) return null;
    switch (action) {
        .attack => {
            std.debug.assert(sideOf(world, actor) != sideOf(world, entity));
            const damage = @max(1, world.get(actor, config.Stats).atk);
            dealDamage(world, entity, &target, damage);
        },
        .skill => |skill| {
            if (!useSkill(world, actor, entity, skill.id, &target)) return null;
        },
        .item => |item| {
            std.debug.assert(world.has(entity, ActorId));
            const use = config.Item.get(item.id).battleUse orelse return null;
            std.debug.assert(use.scope == .oneAlly);
            const inventory = world.getResourcePtr(resource.Inventory);
            if (!inventory.use(item.id, 1)) return null;
            dest.recoverHp(@intCast(use.recoverHp));
        },
        .guard, .escape => unreachable,
    }
    target.hpChange = dest.hp - before;
    world.add(entity, target);
    return .{ .action = action, .next = selectTurn(world, actor) };
}

pub fn enemyAction(world: *const World) Action {
    const actor = currentActor(world);
    const enemy = world.get(actor, spawn.Enemy);
    const mp = world.get(actor, Vitals).mp;
    var best: ?config.Enemy.Action = null;
    for (config.Enemy.get(enemy.id).actions) |action| {
        const skill = Skill.get(action.skill);
        std.debug.assert(skill.scope == .oneEnemy);
        if (mp < skill.mpCost) continue;
        if (best == null or action.rating > best.?.rating) best = action;
    }

    var targets: [Party.maxSlots]ecs.Entity = undefined;
    var count: usize = 0;
    const members, _ = world.slice(ActorId);
    for (members) |member| {
        if (world.get(member, Vitals).hp <= 0) continue;
        targets[count] = member;
        count += 1;
    }
    const target = targets[zhu.random.int(usize, 0, count)];
    if (best) |action| {
        return .{ .skill = .{ .id = action.skill, .target = target } };
    }
    return .{ .attack = target };
}

fn dealDamage(
    world: *World,
    entity: ecs.Entity,
    target: *ActionTarget,
    damage: i32,
) void {
    if (damage <= 0) return;
    target.guarded = world.has(entity, spawn.Guarding);
    const amount = if (target.guarded) @max(1, @divTrunc(damage, 2)) else damage;
    const dest = world.getPtr(entity, Vitals);
    dest.hp = @max(0, dest.hp - amount);
}

fn useSkill(
    world: *World,
    actor: ecs.Entity,
    entity: ecs.Entity,
    id: Skill.Id,
    result: *ActionTarget,
) bool {
    const skill = Skill.get(id);
    const ally = sideOf(world, actor) == sideOf(world, entity);
    std.debug.assert(ally == (skill.scope == .oneAlly));
    const caster = world.getPtr(actor, Vitals);
    std.debug.assert(skill.mpCost >= 0);
    if (caster.mp < skill.mpCost) return false;
    caster.mp -= skill.mpCost;

    const source = world.get(actor, config.Stats);
    switch (skill.effect) {
        .physical => {
            const dest = world.get(entity, config.Stats);
            dealDamage(world, entity, result, source.atk * 4 - dest.def * 2);
        },
        .magical => |bonus| {
            const dest = world.get(entity, config.Stats);
            const damage = source.mat * 3 + bonus - dest.mdf * 2;
            dealDamage(world, entity, result, damage);
        },
        .heal => {
            const target = world.getPtr(entity, Vitals);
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

pub fn finishAction(world: *World) void {
    const phase = world.getResourcePtr(Phase);
    const next = phase.acting.next;
    world.clear(ActionTarget);
    if (next == .ongoing) {
        world.setCurrent(next.ongoing.actor, spawn.Turn);
        if (next.ongoing.newRound) {
            world.getResourcePtr(spawn.Round).number += 1;
            world.clear(spawn.Guarding);
        }
        phase.* = .choose;
        return;
    }

    world.clearCurrent(spawn.Turn);
    if (next == .defeat) {
        phase.* = .defeat;
        return; // 复活时回满 HP 和 MP。
    }

    // 先将战后 HP、MP 同步到队伍副本，再计算升级带来的增量。
    const party = world.getResourcePtr(Party);
    const components = .{ ActorId, Vitals };
    var query = world.query(components);
    while (query.next()) |row| {
        const id, const member = row.gets(components);
        party.setVitals(id, member.hp, member.mp);
    }
    if (next == .victory) {
        phase.* = .{ .victory = victoryRewards(world) };
    } else {
        phase.* = .escaped;
    }
}

pub fn actingMember(world: *const World) ?ecs.Entity {
    const actor = world.current(spawn.Turn) orelse return null;
    return if (sideOf(world, actor) == .party) actor else null;
}

pub fn actingMemberId(world: *const World) ?ActorId {
    const member = actingMember(world) orelse return null;
    return world.get(member, ActorId);
}
