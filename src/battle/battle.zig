const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const config = @import("../config.zig");
const resource = @import("../resource.zig");

const State = @import("State.zig");
const render = @import("render.zig");
const effect = @import("effect.zig");
const menu = @import("menu.zig");
const spawn = @import("spawn.zig");

const World = ecs.World;
const Sprite = spawn.Sprite;
const Encounter = component.map.Encounter;
const Actor = component.actor.Actor;

var battleWorld: World = undefined;
var state: State = undefined;
var rewards: State.Rewards = undefined;
var focusTimer: zhu.Timer = .init(0.18);
pub fn init(allocator: std.mem.Allocator) void {
    battleWorld = World.init(allocator);
    effect.init();
    zhu.sound.fetch(.battleVictory);
    render.init();
}

pub fn deinit() void {
    render.deinit();
    battleWorld.deinit();
}

pub fn enter(sceneWorld: *const World, enemy: ecs.Entity) void {
    std.debug.assert(battleWorld.stats().alive == 0);
    battleWorld.addResource(sceneWorld.getResourcePtr(resource.Inventory));
    const troop = spawn.enter(&battleWorld, sceneWorld, enemy, render.playerPortrait);
    state = State.init(&battleWorld, sceneWorld, troop);
    // 战斗面板的第四个队员位置留给返回按钮。
    std.debug.assert(state.unitCount(.party) < 4);

    const color = sceneWorld.getResourcePtr(resource.Map).clearColor();
    effect.enter();
    render.enter(sceneWorld.getResource(resource.Avatar), color);
    menu.enter();
    std.debug.assert(state.outcome == .ongoing);
    beginTurn();
    updateVisuals(&battleWorld);
}

pub fn exit(sceneWorld: *World) void {
    const enemy = sceneWorld.takeCurrent(Encounter).?;
    switch (state.outcome) {
        .victory => settleVictory(sceneWorld, enemy),
        .escaped, .defeat => resetEnemy(sceneWorld, enemy),
        .ongoing => unreachable,
    }
    battleWorld.reset();
}

fn beginTurn() void {
    focusTimer.restart();
    menu.beginTurn(&state);
}

// 战斗实体上独立挂载的 Timer 表示其生命周期。
fn updateTimers(world: *World, delta: f32) void {
    var removed = false;
    var query = world.query(.{zhu.Timer}).reverse();
    while (query.next()) |row| {
        if (row.getPtr(zhu.Timer).updateRunning(delta)) continue;
        world.destroyEntity(row.entity);
        removed = true;
    }
    // 交换删除会打乱顺序，恢复旧飘字先绘制的顺序。
    if (removed) world.sort(zhu.Timer, {}, olderFirst);
}

fn olderFirst(_: void, a: zhu.Timer, b: zhu.Timer) bool {
    return a.elapsed > b.elapsed;
}

// 血条在动作结束后仍可继续显示，选中目标时保持不透明。
fn updateHealthBar(world: *World, delta: f32) void {
    const target = world.current(spawn.Targeted);
    if (target) |entity| _ = spawn.healthBar(world, entity);

    var query = world.query(.{spawn.HealthBar}).reverse();
    while (query.next()) |row| {
        const bar = row.getPtr(spawn.HealthBar);
        bar.remaining -= delta;
        if (row.entity == target) {
            bar.remaining = @max(bar.remaining, spawn.HealthBar.fadeTime);
        } else if (bar.remaining <= 0) {
            world.remove(row.entity, spawn.HealthBar);
        }
    }
}

fn updateMoves(world: *World) void {
    var query = world.query(.{ zhu.Timer, zhu.motion.Move, spawn.Visual });
    while (query.next()) |row| {
        const timer, const move = row.gets(.{ zhu.Timer, zhu.motion.Move });
        row.getPtr(spawn.Visual).offset = move.sample(timer.progress());
    }
}

fn updateFades(world: *World) void {
    var query = world.query(.{ zhu.Timer, zhu.motion.Fade, spawn.Visual });
    while (query.next()) |row| {
        const timer, const fade = row.gets(.{ zhu.Timer, zhu.motion.Fade });
        row.getPtr(spawn.Visual).alpha = fade.sample(timer.progress());
    }
}

fn updateZooms(world: *World) void {
    var query = world.query(.{ zhu.Timer, zhu.motion.Zoom, spawn.Visual });
    while (query.next()) |row| {
        const timer, const zoom = row.gets(.{ zhu.Timer, zhu.motion.Zoom });
        row.getPtr(spawn.Visual).scale = zoom.sample(timer.progress());
    }
}

fn updateSprites(world: *World, delta: f32) void {
    var query = world.query(.{ Sprite, spawn.Vitals });
    while (query.next()) |row| {
        const value = row.get(spawn.Vitals).hp;
        if (render.hp(row.entity, value) <= 0) continue;
        _ = row.getPtr(Sprite).animator.update(delta);
    }
}

fn updateVisuals(world: *World) void {
    const actor = state.actingMember();
    const target = world.current(spawn.Targeted);
    var query = world.query(.{ Sprite, spawn.Vitals, spawn.Visual });
    while (query.next()) |row| {
        const entity = row.entity;
        const alive = render.hp(entity, row.get(spawn.Vitals).hp) > 0;
        const visual = row.getPtr(spawn.Visual);
        visual.* = render.pose(entity, alive);
        if (state.outcome == .victory and alive and state.sideOf(entity) == .party) {
            const bob = @sin(menu.victory.elapsed * std.math.tau * 1.2) * 2;
            visual.offset = visual.offset.add(.xy(-8, -2 + bob));
            visual.tint(1.10, 1.08, 0.90);
        } else if (actor == entity) {
            const step = zhu.Vector2.xy(-12, -2).scale(focusTimer.ease(.quadOut));
            visual.offset = visual.offset.add(step);
        }

        const sprite = row.getPtr(Sprite);
        sprite.shadow = if (alive) .normal else .hidden;
        if (target == entity) {
            if (alive) sprite.shadow = .highlighted;
            visual.color = .rgb(255, 209, 107);
            visual.colorScale = 1;
            visual.alpha = 1;
        }
    }
}

pub fn update(delta: f32) State.Outcome {
    // 菜单处理完输入后再读取目标，动画播放期间也要继续计时。
    defer updateVisuals(&battleWorld);
    defer updateHealthBar(&battleWorld, delta);
    effect.update(delta);
    updateTimers(&battleWorld, delta);
    const finished = render.update(&battleWorld, delta);
    updateMoves(&battleWorld);
    updateFades(&battleWorld);
    updateZooms(&battleWorld);
    updateSprites(&battleWorld, delta);

    if (render.active()) return .ongoing;
    if (state.outcome == .victory) {
        if (!menu.victory.update(delta)) return .ongoing;
        return .victory;
    }
    if (state.outcome == .defeat) {
        if (!menu.defeat.update()) return .ongoing;
        return .defeat;
    }
    if (finished) |result| {
        state.finishAction(result);
        switch (state.outcome) {
            .ongoing => beginTurn(),
            .victory => {
                rewards = state.victoryRewards();
                menu.victory.begin();
                zhu.sound.play(.battleVictory);
            },
            .defeat => menu.defeat.begin(),
            .escaped => return .escaped,
        }
        return .ongoing;
    }

    var action: State.Action = undefined;
    if (state.actingMember() != null) {
        focusTimer.update(delta);
        action = menu.update(&battleWorld, &state, delta) orelse return .ongoing;
    } else {
        action = state.enemyAction();
    }
    const result = state.resolve(action);
    menu.showResult(&battleWorld, &state, result);
    const resolved = result orelse return .ongoing;
    render.begin(&state, resolved);
    return .ongoing;
}

fn settleVictory(sceneWorld: *World, enemy: ecs.Entity) void {
    const notice = sceneWorld.getResourcePtr(resource.Notice).normal();
    notice.reset();
    const inventory = battleWorld.getResource(*resource.Inventory);
    if (rewards.gold > 0 and rewards.gold <= std.math.maxInt(u32) - inventory.gold) {
        inventory.gold += rewards.gold;
        notice.addLineI18n(.@"reward.gold_gained", .{ .amount = rewards.gold });
    }
    if (rewards.exp > 0) {
        notice.addLineI18n(.@"reward.exp_gained", .{ .amount = rewards.exp });
    }
    const members, const ids = battleWorld.slice(resource.Party.ActorId);
    for (members, ids) |entity, id| {
        const level = rewards.levelUp(state.party, id) orelse continue;
        var stats: [48]u8 = undefined;
        var line: [160]u8 = undefined;
        const name = spawn.unitName(&battleWorld, entity);
        const args = .{ name, level.level, level.stats(&stats) };
        notice.addLine(zhu.format(&line, "{s} Lv.{d} {s}", args));
    }
    state.party.* = rewards.party;

    for (std.enums.values(config.Item.Id)) |id| {
        const count = rewards.drops.get(id);
        if (count == 0) continue;
        const left = inventory.add(id, count);
        const name = zhu.i18n.get(config.Item.get(id).name);
        if (left < count) {
            const args = .{ .item = name, .count = count - left };
            notice.addLineI18n(.@"reward.item_gained", args);
        }
        if (left > 0) {
            const args = .{ .item = name, .count = left };
            notice.addLineI18n(.@"reward.item_missed", args);
        }
    }

    const quests = sceneWorld.getResourcePtr(resource.Quest);
    const before = quests.*;
    const troop = state.enemyTroop;
    quests.recordDefeat(troop.enemyId(), @intCast(troop.count()));
    for (std.enums.values(config.Quest.Id)) |id| {
        const entry = quests.get(id);
        if (entry.progress == before.get(id).progress) continue;
        const args = .{ .quest = zhu.i18n.get(config.Quest.get(id).title) };
        if (entry.status == .ready) {
            notice.addLineI18n(.@"reward.quest_ready", args);
        } else {
            notice.addLineI18n(.@"reward.quest_updated", args);
        }
    }
    const id = sceneWorld.getResourcePtr(resource.Map).id;
    const entry = sceneWorld.getResourcePtr(resource.Maps).get(id);
    entry.recordVictory(sceneWorld.allocator, sceneWorld.get(enemy, Encounter));
    sceneWorld.destroyEntity(enemy);
}

fn resetEnemy(sceneWorld: *World, enemy: ecs.Entity) void {
    // 敌人归位后等待冷却结束再巡逻。
    const encounter = sceneWorld.getPtr(enemy, Encounter);
    encounter.cooldown = 1;
    const wander = sceneWorld.getPtr(enemy, component.actor.Wander);
    sceneWorld.getPtr(enemy, component.Position).* = wander.home;
    sceneWorld.getPtr(enemy, component.motion.Velocity).value = .zero;
    sceneWorld.getPtr(enemy, Actor).action = .idle;
    wander.target = wander.home;
    wander.moving = false;
    wander.waitTimer = encounter.cooldown;
    wander.stuckTimer = 0;
}

pub fn draw() void {
    render.draw(&battleWorld);
    menu.draw(&state);
    switch (state.outcome) {
        .victory => menu.victory.draw(&state, &rewards),
        .defeat => menu.defeat.draw(),
        .ongoing, .escaped => {},
    }
}
