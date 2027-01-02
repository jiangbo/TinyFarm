const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const config = @import("../config.zig");
const resource = @import("../resource.zig");

const State = @import("State.zig");
const animation = @import("animation.zig");
const effect = @import("effect.zig");
const menu = @import("menu.zig");
const spawn = @import("spawn.zig");

const World = ecs.World;
const Sprite = spawn.Sprite;
const Encounter = component.map.Encounter;
const Actor = component.actor.Actor;

// 预留区左半边放头像，右半边按两行两列放朝左的待机帧。
const playerAtlas = zhu.image(.ZhuYuReserved);
const playerParts = zhu.Sheet.init(playerAtlas, .all(64));
const playerPortrait = playerParts.get(0);
const playerFrames = zhu.Sheet.init(playerParts.get(1), .all(32));

var world: World = undefined;
var state: State = undefined;
var rewards: State.Rewards = undefined;
var focusTimer: zhu.Timer = .init(0.18);
var clearColor: zhu.Color = undefined;
var ground: zhu.Image = undefined;
var backdrop: zhu.Image = undefined;
var playerCanvas: zhu.graphics.RenderTarget = .{};
var playerPending = false;

pub fn init(allocator: std.mem.Allocator) void {
    world = World.init(allocator);
    effect.init();
    zhu.sound.fetch(.battleVictory);
    ground = zhu.assets.loadImage(.battleGround, .{});
    backdrop = zhu.assets.loadImage(.battleBackdrop, .{});
    playerCanvas = zhu.graphics.createRenderTarget(playerAtlas.size, .nearest);
}

pub fn deinit() void {
    playerCanvas.deinit();
    world.deinit();
}

pub fn enter(sceneWorld: *const World, enemy: ecs.Entity) void {
    std.debug.assert(world.stats().alive == 0);
    clearColor = sceneWorld.getResourcePtr(resource.Map).clearColor();
    world.addResource(sceneWorld.getResourcePtr(resource.Inventory));
    const troop = spawn.enter(&world, sceneWorld, enemy);
    state = State.init(&world, sceneWorld, troop);
    // 战斗面板的第四个队员位置留给返回按钮。
    std.debug.assert(state.unitCount(.party) < 4);

    playerPending = true;
    effect.enter();
    animation.enter();
    var actor = sceneWorld.get(enemy, Actor);
    actor.action = .idle;
    actor.facing = .down;
    const portrait = actor.animation().image(actor.frameRow(), 0).?;
    menu.enter(playerPortrait, portrait);
    std.debug.assert(state.outcome == .ongoing);
    beginTurn();
}

pub fn exit(sceneWorld: *World) void {
    const enemy = sceneWorld.takeCurrent(Encounter).?;
    switch (state.outcome) {
        .victory => settleVictory(sceneWorld, enemy),
        .escaped, .defeat => resetEnemy(sceneWorld, enemy),
        .ongoing => unreachable,
    }
    world.reset();
}

fn beginTurn() void {
    focusTimer.restart();
    menu.beginTurn(&state);
}

// 战斗实体上独立挂载的 Timer 表示其生命周期。
fn updateTimers(delta: f32) void {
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

fn updateSprites(delta: f32) void {
    var query = world.query(.{ Sprite, spawn.Vitals });
    while (query.next()) |row| {
        const value = row.get(spawn.Vitals).hp;
        if (animation.hp(row.entity, value) <= 0) continue;
        _ = row.getPtr(Sprite).animator.update(delta);
    }
}

pub fn update(delta: f32) State.Outcome {
    // 菜单处理完输入后再读取目标，动画播放期间也要继续计时。
    defer animation.updateHealthBar(&world, delta);
    effect.update(delta);
    updateTimers(delta);
    const finished = animation.update(&world, delta);
    animation.updateMoves(&world);
    animation.updateFades(&world);
    animation.updateZooms(&world);
    updateSprites(delta);

    if (animation.active()) return .ongoing;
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
        action = menu.update(&world, &state, delta) orelse return .ongoing;
    } else {
        action = state.enemyAction();
    }
    const result = state.resolve(action);
    menu.showResult(&world, &state, result);
    const resolved = result orelse return .ongoing;
    animation.begin(&state, resolved);
    return .ongoing;
}

fn settleVictory(sceneWorld: *World, enemy: ecs.Entity) void {
    const notice = sceneWorld.getResourcePtr(resource.Notice).normal();
    notice.reset();
    const inventory = world.getResource(*resource.Inventory);
    if (rewards.gold > 0 and rewards.gold <= std.math.maxInt(u32) - inventory.gold) {
        inventory.gold += rewards.gold;
        notice.addLineI18n(.@"reward.gold_gained", .{ .amount = rewards.gold });
    }
    if (rewards.exp > 0) {
        notice.addLineI18n(.@"reward.exp_gained", .{ .amount = rewards.exp });
    }
    for (state.party.activeMembers()) |id| {
        const level = rewards.levelUp(state.party, id) orelse continue;
        var stats: [48]u8 = undefined;
        var line: [160]u8 = undefined;
        const name = state.avatar.memberName(id);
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
    // 战斗期间外观固定，图集加载完成后只合成一次。
    if (playerPending and playerAtlas.isReady()) {
        zhu.batch.beginDraw(.all(0), .{ .target = &playerCanvas });
        _ = zhu.batch.useCamera(.window);
        state.avatar.drawPortrait(.zero, playerPortrait.size.x);
        for (Sprite.player.idle.clip) |frame| {
            const image = playerFrames.get(frame.index);
            state.avatar.draw(image.offset.sub(playerAtlas.offset), .{
                .pose = .{ .row = Sprite.player.row },
                .frame = frame.index,
                .size = image.size,
            });
        }
        zhu.batch.copyImage(playerCanvas.image, playerAtlas);
        playerPending = false;
        zhu.batch.useTarget(clearColor, .{});
    } else {
        zhu.batch.beginDraw(clearColor, .{});
        _ = zhu.batch.useCamera(.window);
    }

    drawLayer(ground, 1);
    drawLayer(backdrop, 0.4);

    for (0..state.unitCount(.enemy)) |i| drawUnit(.enemy, i);
    for (0..state.unitCount(.party)) |i| drawUnit(.party, i);
    effect.draw();
    animation.drawHealthBars(&world);
    animation.drawPopups(&world);
    menu.draw(&state);
    switch (state.outcome) {
        .victory => menu.victory.draw(&state, &rewards),
        .defeat => menu.defeat.draw(),
        .ongoing, .escaped => {},
    }
}

fn drawUnit(side: spawn.Side, i: usize) void {
    const entity = state.entity(side, i);
    const sprite = world.getPtr(entity, Sprite);
    const alive = animation.hp(entity, world.get(entity, spawn.Vitals).hp) > 0;
    const pose = animation.pose(entity, alive);
    var pos = world.get(entity, component.Position).add(pose.offset);
    var option = pose.option;
    if (side == .party) {
        if (state.outcome == .victory and alive) {
            const bob = @sin(menu.victory.elapsed * std.math.tau * 1.2) * 2;
            pos = pos.add(.xy(-8, -2 + bob));
            option = option.withFloatColor(1.10, 1.08, 0.90, 1);
        } else if (state.actingMember() == entity) {
            pos = pos.add(zhu.Vector2.xy(-12, -2).scale(focusTimer.ease(.quadOut)));
        }
    }
    const targeted = world.current(spawn.Targeted) == entity;
    if (alive) drawShadow(sprite, pos, targeted);
    const frame = sprite.animator.frameIndex();
    const image = sprite.idle.image(sprite.row, frame) orelse playerFrames.get(frame);
    option.size = Sprite.size;
    option.flip.x = sprite.flip;
    if (targeted) {
        option.color = .rgb(255, 209, 107);
        option.colorScale = 1;
    }
    zhu.batch.drawImage(image, pos.add(sprite.offset), option);
}

fn drawShadow(sprite: *const Sprite, position: zhu.Vector2, targeted: bool) void {
    // 阴影以图片底边为基准，配置偏移使用屏幕像素。
    const foot = position.addY(sprite.offset.y + Sprite.size.y - 15);
    const shadowCenter = foot.add(sprite.shadowOffset);
    const shadowSize = zhu.Vector2.xy(32, 12);
    const circle = zhu.batch.getCircleImage();
    zhu.batch.drawImage(circle, shadowCenter, .{
        .anchor = .center,
        .size = shadowSize,
        .color = .rgba(8, 13, 20, 102),
    });

    if (targeted) {
        zhu.batch.drawImage(circle, shadowCenter, .{
            .anchor = .center,
            .size = shadowSize.mul(.xy(1.16, 1.2)),
            .color = .rgba(255, 173, 77, 163),
        });
    }
}

fn drawLayer(image: zhu.Image, vertical: f32) void {
    const screen = zhu.camera.size();
    const source = image.rect().fit(screen, .xy(0.5, vertical));
    zhu.batch.drawImage(image.sub(source), .zero, .{ .size = screen });
}
