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
const Phase = State.Phase;
const Visual = zhu.motion.Visual;
const Sprite = spawn.Sprite;
const Motion = spawn.Motion;
const Color = zhu.Color;
const pi = std.math.pi;
const settings = &resource.settings.battle;
const Encounter = component.map.Encounter;
const Actor = component.actor.Actor;

var battleWorld: World = undefined;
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
    battleWorld.addResource(sceneWorld.getResource(resource.Inventory));
    battleWorld.addResource(sceneWorld.getResource(resource.Party));
    spawn.enter(&battleWorld, sceneWorld, enemy, render.playerPortrait);
    State.init(&battleWorld);
    // 战斗面板的第四个队员位置留给返回按钮。
    std.debug.assert(battleWorld.count(resource.Party.ActorId) < 4);

    const color = sceneWorld.getResourcePtr(resource.Map).clearColor();
    effect.enter();
    render.enter(sceneWorld.getResource(resource.Avatar), color);
    menu.enter();
    beginTurn();
    updateVisuals(&battleWorld);
}

pub fn exit(sceneWorld: *World) void {
    const enemy = sceneWorld.takeCurrent(Encounter).?;
    // 所有结局都保留道具消耗，胜利掉落再放入腾出空间后的背包。
    sceneWorld.getResourcePtr(resource.Inventory).* =
        battleWorld.getResource(resource.Inventory);
    const phase = battleWorld.getResourcePtr(Phase);
    if (phase.* != .defeat) {
        sceneWorld.getResourcePtr(resource.Party).* =
            battleWorld.getResource(resource.Party);
    }
    switch (phase.*) {
        .victory => |*rewards| settleVictory(sceneWorld, enemy, rewards),
        .escaped, .defeat => resetEnemy(sceneWorld, enemy),
        .choose, .acting => unreachable,
    }
    battleWorld.reset();
}

pub fn update(delta: f32) State.Outcome {
    const world = &battleWorld;
    // 命中新建的特效和飘字已计入命中后的时间，避免重复推进。
    effect.update(delta);
    updateTimers(world, delta);

    const outcome = updatePhase(world, delta);

    updateMoves(world);
    updateFades(world);
    updateZooms(world);
    updateSprites(world, delta);
    updateHealthBar(world, delta);
    updateVisuals(world);
    return outcome;
}

fn updatePhase(world: *World, delta: f32) State.Outcome {
    const phase = world.getResourcePtr(Phase);
    switch (phase.*) {
        .choose => {
            var action: State.Action = undefined;
            if (State.actingMember(world) != null) {
                focusTimer.update(delta);
                action = menu.update(world, delta) orelse return .ongoing;
            } else {
                action = State.enemyAction(world);
            }
            const resolved = State.resolve(world, action);
            menu.showResult(world, if (resolved) action else null);
            if (resolved) beginMotion(action);
        },
        .acting => {
            if (updateMotion(world, delta)) return .ongoing;
            State.finishAction(world);
            switch (phase.*) {
                .choose => beginTurn(),
                .victory => {
                    menu.victory.begin();
                    zhu.sound.play(.battleVictory);
                },
                .defeat => menu.defeat.begin(),
                .escaped => return .escaped,
                .acting => unreachable,
            }
        },
        .victory => if (menu.victory.update(delta)) return .victory,
        .defeat => if (menu.defeat.update()) return .defeat,
        .escaped => return .escaped,
    }
    return .ongoing;
}

fn beginTurn() void {
    focusTimer.restart();
    menu.beginTurn(&battleWorld);
}

pub fn draw() void {
    render.draw(&battleWorld);
    menu.draw(&battleWorld);
    switch (battleWorld.getResourcePtr(Phase).*) {
        .victory => |*rewards| menu.victory.draw(&battleWorld, rewards),
        .defeat => menu.defeat.draw(),
        .choose, .acting, .escaped => {},
    }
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

fn updateMoves(world: *World) void {
    var query = world.query(.{ zhu.Timer, zhu.motion.Move, Visual });
    while (query.next()) |row| {
        const timer, const move = row.gets(.{ zhu.Timer, zhu.motion.Move });
        row.getPtr(Visual).offset = move.sample(timer.progress());
    }
}

fn updateFades(world: *World) void {
    var query = world.query(.{ zhu.Timer, zhu.motion.Fade, Visual });
    while (query.next()) |row| {
        const timer, const fade = row.gets(.{ zhu.Timer, zhu.motion.Fade });
        row.getPtr(Visual).alpha = fade.sample(timer.progress());
    }
}

fn updateZooms(world: *World) void {
    var query = world.query(.{ zhu.Timer, zhu.motion.Zoom, Visual });
    while (query.next()) |row| {
        const timer, const zoom = row.gets(.{ zhu.Timer, zhu.motion.Zoom });
        row.getPtr(Visual).scale = .all(zoom.sample(timer.progress()));
    }
}

fn updateSprites(world: *World, delta: f32) void {
    var query = world.query(.{ Sprite, spawn.Vitals });
    while (query.next()) |row| {
        if (row.get(spawn.Vitals).displayHp <= 0) continue;
        _ = row.getPtr(Sprite).animator.update(delta);
    }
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

const windupTime = 0.08;
const lungeTime = 0.14;

fn beginMotion(action: State.Action) void {
    _, const targets = battleWorld.slice(spawn.ActionTarget);
    for (targets) |*target| target.effect = impactEffect(action, target.hpChange);

    const motion: Motion = switch (action) {
        .attack => |entity| attackMotion(entity),
        .skill => |skill| switch (skill.id) {
            .attack, .bash => attackMotion(skill.target),
            .fire_1, .thunder_1 => castMotion(skill.target, 0.46, 0.92),
            .heal_1 => castMotion(skill.target, 0.42, 0.84),
            .poison_spit => castMotion(skill.target, 0.92 * 0.55, 0.92),
        },
        .guard => castMotion(null, 0.92 * 0.55, 0.92),
        .item => .{ .kind = .item, .impact = 0.16, .duration = 0.46 },
        .escape => .{ .kind = .escape, .impact = 0.16, .duration = 0.46 },
    };
    battleWorld.add(State.currentActor(&battleWorld), motion);
}

fn attackMotion(target: ecs.Entity) Motion {
    return .{
        .kind = .{ .attack = forwardOffset(target, true) },
        .impact = windupTime + lungeTime,
        .duration = 0.72,
    };
}

fn castMotion(target: ?ecs.Entity, impact: f32, duration: f32) Motion {
    return .{
        .kind = .{ .cast = forwardOffset(target, false) },
        .impact = impact,
        .duration = duration,
    };
}

fn forwardOffset(target: ?ecs.Entity, attack: bool) zhu.Vector2 {
    const actor = State.currentActor(&battleWorld);
    if (target) |dest| {
        if (dest != actor) {
            const from = battleWorld.get(actor, component.Position);
            const delta = battleWorld.get(dest, component.Position).sub(from);
            const distance = delta.length();
            var step: f32 = 14;
            if (attack) step = std.math.clamp(distance * 0.34, 18, 64);
            return delta.scale(step / distance);
        }
    }
    return .xy(if (State.sideOf(&battleWorld, actor) == .party) -14 else 14, 0);
}

fn impactEffect(action: State.Action, hpChange: i32) ?spawn.EffectKind {
    return switch (action) {
        .attack => .hit,
        .skill => |skill| switch (skill.id) {
            .attack => .hit,
            .bash => if (hpChange < 0) .hit else null,
            .fire_1 => .fire,
            .thunder_1 => .thunder,
            .heal_1 => .heal,
            .poison_spit => null,
        },
        .guard, .escape, .item => null,
    };
}

// 返回行动是否仍在播放。结束帧先补齐命中表现，再移除动作。
fn updateMotion(world: *World, delta: f32) bool {
    const actor = State.currentActor(world);
    const motion = world.getPtr(actor, Motion);
    const speed = settings.animationSpeed();
    const impact = motion.impact;
    const before = motion.elapsed;
    motion.elapsed += delta * speed;
    const finished = motion.elapsed >= motion.duration;
    if (motion.elapsed >= impact) {
        // 命中当帧只推进命中后经过的实际时间。
        const elapsed = (motion.elapsed - @max(before, impact)) / speed;
        const entities, const targets = world.slice(spawn.ActionTarget);
        for (entities, targets) |entity, target| {
            if (before < impact) {
                onImpact(world, entity, target, elapsed);
            }
            const step = if (finished) 1 else elapsed * 10;
            updateBarRatio(world, entity, step);
        }
    }
    if (finished) world.remove(actor, Motion);
    return !finished;
}

fn onImpact(
    world: *World,
    entity: ecs.Entity,
    target: spawn.ActionTarget,
    elapsed: f32,
) void {
    const anchor = world.get(entity, component.Position);
    if (target.effect) |kind| effect.play(kind, anchor, elapsed);
    const change = target.hpChange;
    if (change == 0) return;
    // 新血条先取命中前的显示比例，再同步目标血量。
    if (spawn.healthBar(world, entity)) |bar| {
        bar.remaining = 2 + spawn.HealthBar.fadeTime;
    }
    const vitals = world.getPtr(entity, spawn.Vitals);
    vitals.displayHp = vitals.hp;
    if (!settings.showDamagePopup) return;
    spawn.damagePopup(world, anchor, change, elapsed);
}

fn updateBarRatio(world: *World, entity: ecs.Entity, step: f32) void {
    const bar = world.getPtr(entity, ?spawn.HealthBar) orelse return;
    const vitals = world.get(entity, spawn.Vitals);
    const ratio = zhu.ratio(vitals.displayHp, vitals.maxHp);
    bar.ratio = zhu.approach(bar.ratio, ratio, step);
}

fn updateVisuals(world: *World) void {
    const actor = State.actingMember(world);
    const victory = world.getResourcePtr(Phase).* == .victory;
    const target = world.current(spawn.Targeted);
    var query = world.query(.{ Sprite, spawn.Vitals, Visual });
    while (query.next()) |row| {
        const entity = row.entity;
        const alive = row.get(spawn.Vitals).displayHp > 0;
        const visual = row.getPtr(Visual);
        visual.* = pose(world, entity, alive);
        if (victory and alive and State.sideOf(world, entity) == .party) {
            const bob = @sin(menu.victory.elapsed * std.math.tau * 1.2) * 2;
            visual.offset = visual.offset.add(.xy(-8, -2 + bob));
            visual.color = .rgb(1.10, 1.08, 0.90);
        } else if (actor == entity) {
            const step = zhu.Vector2.xy(-12, -2).scale(focusTimer.ease(.quadOut));
            visual.offset = visual.offset.add(step);
        }

        const sprite = row.getPtr(Sprite);
        sprite.shadow = if (alive) .normal else .hidden;
        if (target == entity) {
            if (alive) sprite.shadow = .highlighted;
            visual.color = zhu.Color.rgb(255, 209, 107).toFloat();
            visual.alpha = 1;
        }
    }
}

fn pose(world: *const World, entity: ecs.Entity, alive: bool) Visual {
    var result: Visual = .{};
    var fall = zhu.motion.Progress.init(1);
    var flash = false;
    if (world.get(entity, ?Motion)) |motion| applyMotion(world, &result, motion);
    if (world.get(entity, ?spawn.ActionTarget)) |target| {
        const motion = world.get(State.currentActor(world), Motion);
        const t = (motion.elapsed - motion.impact) / 0.30;
        const hit = target.hpChange < 0 or target.addedStatus != null;
        if (t >= 0 and t <= 1 and hit) {
            const direction: f32 = if (@sin(t * pi * 10) >= 0) 1 else -1;
            result.offset.x += direction * (1 - t) * 7;
            flash = true;
        }
        const start = @max(0.36, motion.impact);
        fall = zhu.motion.Progress.range(start, motion.duration, motion.elapsed)
            .ease(.smoothstep);
    }
    if (!alive) {
        result.offset.y += fall.scale(10);
        result.radian = fall.scale(pi / 2.0);
        const color = if (flash) Color.rgb(151, 64, 73) else Color.rgb(115, 122, 140);
        result.color = color.toFloat();
        result.alpha = 0.65 * fall.mix(1, 0.38);
    } else if (flash) {
        result.color = .rgb(1.32, 0.52, 0.52);
    }
    return result;
}

fn applyMotion(world: *const World, visual: *Visual, motion: Motion) void {
    const elapsed = motion.elapsed;
    const duration = motion.duration;
    switch (motion.kind) {
        .attack => |forward| {
            var seq = zhu.motion.Sequence.init(elapsed);
            if (seq.step(windupTime)) |p| {
                const prepare = p.ease(.smoothstep);
                visual.offset = forward.scale(prepare.scale(-0.2));
                visual.scale = .all(prepare.mix(1, 1.015));
            } else if (seq.step(lungeTime)) |p| {
                const lunge = p.ease(.smoothstep);
                const jump = lunge.pulse();
                const distance = lunge.mix(-0.2, 1);
                visual.offset = forward.scale(distance).addY(jump.scale(-8));
                visual.scale = .all(jump.mix(1, 1.03));
            } else if (seq.step(0.20)) |p| {
                visual.offset = forward.scale(p.ease(.smoothstep).mix(1, 0));
            }
        },
        .cast => |forward| {
            const t = elapsed / duration;
            const step = @min(t / 0.30, (1 - t) / 0.24);
            const pulse = zhu.motion.Progress.init(t).pulse();
            visual.offset = forward.scale(zhu.applyEase(.smoothstep, step));
            visual.offset.y += pulse.scale(-2);
            visual.scale = .all(pulse.mix(1, 1.018));
            visual.color = .rgb(1.08, 1.05, 1.18);
        },
        .item => {
            const pulse = zhu.motion.Progress.init(elapsed / duration).pulse();
            visual.offset.y = pulse.scale(-4);
            visual.scale = .all(pulse.mix(1, 1.035));
        },
        .escape => {
            const time = zhu.motion.Progress.init(elapsed / duration);
            const pulse = time.pulse();
            if (world.getResourcePtr(Phase).acting.escaped) {
                visual.offset.x = time.scale(36);
            } else {
                visual.offset.x = pulse.scale(16);
            }
            visual.scale = .all(pulse.mix(1, 1.035));
        },
    }
}

fn settleVictory(
    sceneWorld: *World,
    enemy: ecs.Entity,
    rewards: *const State.Rewards,
) void {
    const notice = sceneWorld.getResourcePtr(resource.Notice).normal();
    notice.reset();
    const inventory = sceneWorld.getResourcePtr(resource.Inventory);
    if (rewards.gold > 0 and rewards.gold <= std.math.maxInt(u32) - inventory.gold) {
        inventory.gold += rewards.gold;
        notice.addLineI18n(.@"reward.gold_gained", .{ .amount = rewards.gold });
    }
    if (rewards.exp > 0) {
        notice.addLineI18n(.@"reward.exp_gained", .{ .amount = rewards.exp });
    }
    const members, const ids = battleWorld.slice(resource.Party.ActorId);
    for (members, ids) |entity, id| {
        const level = rewards.levelUps.get(id) orelse continue;
        var stats: [48]u8 = undefined;
        var line: [160]u8 = undefined;
        const name = spawn.unitName(&battleWorld, entity);
        const args = .{ name, level.level, level.stats(&stats) };
        notice.addLine(zhu.format(&line, "{s} Lv.{d} {s}", args));
    }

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
    _, const enemies = battleWorld.slice(spawn.Enemy);
    for (enemies) |identity| quests.recordDefeat(identity.id, 1);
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
