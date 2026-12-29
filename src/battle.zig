const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("component.zig");
const config = @import("config.zig");
const resource = @import("resource.zig");

const State = @import("battle/State.zig");
const animation = @import("battle/animation.zig");
const menu = @import("battle/menu.zig");

const World = ecs.World;
const Party = resource.Party;
const ActorId = Party.ActorId;
const Encounter = component.map.Encounter;
const Actor = component.actor.Actor;
const scale = 2;
const spriteSize = zhu.Vector2.all(32 * scale);

// 预留区左半边放头像，右半边按两行两列放朝左的待机帧。
const playerAtlas = zhu.image(.ZhuYuReserved);
const playerParts = zhu.Sheet.init(playerAtlas, .all(64));
const playerPortrait = playerParts.get(0);
const playerFrames = zhu.Sheet.init(playerParts.get(1), .all(32));
const playerActor: Actor = .{ .facing = .left, .rows = config.player.rows };
const playerIdle = config.player.animations.idle.?;

const Sprite = struct {
    idle: zhu.Animation,
    animator: zhu.Animator,
    offset: zhu.Vector2,
    row: u8,
    flip: bool,
    shadowOffset: zhu.Vector2 = .zero,

    fn init(actor: Actor, idle: zhu.Animation, offset: zhu.Vector2) Sprite {
        return .{
            .idle = idle,
            .animator = idle.animator(),
            .offset = offset.scale(scale),
            .row = actor.frameRow(),
            .flip = actor.flip(),
        };
    }

    fn member(id: ActorId) Sprite {
        const npc = switch (id) {
            .player => {
                return Sprite.init(playerActor, playerIdle, config.player.offset);
            },
            .lyria => config.characters.lyria,
            .tori => config.characters.tori,
        };
        const actor: Actor = .{ .facing = .left, .rows = npc.rows };
        return Sprite.init(actor, npc.animations.idle.?, npc.offset);
    }

    fn drawShadow(self: *const Sprite, position: zhu.Vector2, targeted: bool) void {
        // 阴影以图片底边为基准，配置偏移使用屏幕像素。
        const foot = position.addY(self.offset.y + spriteSize.y - 15);
        const shadowCenter = foot.add(self.shadowOffset);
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
};

var state: State = undefined;
var focusTimer: zhu.Timer = .init(0.18);
var sprites: [Party.maxSlots]Sprite = undefined;
var clearColor: zhu.Color = undefined;
var ground: zhu.Image = undefined;
var backdrop: zhu.Image = undefined;
var monster: Sprite = undefined;
var monsterFrames: [State.maxMonsters]u32 = undefined;
var playerCanvas: zhu.graphics.RenderTarget = .{};
var playerPending = false;
var additive: zhu.graphics.Pipeline = undefined;

pub fn init() void {
    additive = zhu.graphics.createQuadPipeline(.add);
    ground = zhu.assets.loadImage(.battleGround, .{});
    backdrop = zhu.assets.loadImage(.battleBackdrop, .{});
    playerCanvas = zhu.graphics.createRenderTarget(playerAtlas.size, .nearest);
}

pub fn deinit() void {
    playerCanvas.deinit();
}

pub fn enter(world: *const World, enemy: ecs.Entity) void {
    clearColor = world.getResource(resource.Map).clearColor();
    const troop = world.get(enemy, Encounter).troop;
    state = State.init(world, troop);
    for (state.party.activeMembers(), 0..) |id, i| {
        sprites[i] = Sprite.member(id);
    }

    // 当前敌群只含一种怪物，全组同步播放待机动画。
    // 在角色副本上调整动作和朝向，保留地图上的巡逻状态。
    var actor = world.get(enemy, Actor);
    actor.action = .idle;
    actor.facing = .right;
    const offset = world.get(enemy, component.render.Sprite).offset;
    monster = Sprite.init(actor, actor.animation(), offset);
    monsterFrames = @splat(monster.animator.frameIndex());
    monster.shadowOffset = troop.enemy().visual.shadowOffset;
    actor.facing = .down;
    playerPending = true;
    animation.enter();
    menu.enter(playerPortrait, monster.idle.image(actor.frameRow(), 0).?);
    std.debug.assert(state.outcome == .ongoing);
    beginTurn();
}

fn beginTurn() void {
    focusTimer.restart();
    menu.beginTurn(&state);
}

pub fn update(world: *World, delta: f32) State.Outcome {
    const finished = animation.update(delta);
    _ = monster.animator.update(delta);
    // 只同步存活敌人的帧号，倒下的敌人保留各自最后一帧。
    const frame = monster.animator.frameIndex();
    for (0..state.enemyTroop.count()) |i| {
        animation.updateBar(i, delta, menu.isTarget(.enemy, i));
        if (animation.hp(&state, .enemy, i) > 0) monsterFrames[i] = frame;
    }
    for (0..state.unitCount(.party)) |i| {
        if (animation.hp(&state, .party, i) > 0) _ = sprites[i].animator.update(delta);
    }

    if (animation.active()) return .ongoing;
    if (finished) |result| {
        state.finishAction(result);
        if (state.outcome != .ongoing) return leave(world);
        beginTurn();
        return .ongoing;
    }

    var action: State.Action = undefined;
    if (state.actingMemberId() != null) {
        focusTimer.update(delta);
        action = menu.update(&state, delta) orelse return .ongoing;
    } else {
        action = state.enemyAction();
    }
    const result = state.resolve(action) orelse return .ongoing;
    menu.close();
    animation.begin(&state, result);
    return .ongoing;
}

fn leave(world: *World) State.Outcome {
    const enemy = world.takeCurrent(Encounter).?;
    if (state.outcome == .victory) {
        world.destroyEntity(enemy);
        return .victory;
    }

    // 敌人归位后等待冷却结束再巡逻。
    const encounter = world.getPtr(enemy, Encounter);
    encounter.cooldown = 1;
    const wander = world.getPtr(enemy, component.actor.Wander);
    world.getPtr(enemy, component.Position).* = wander.home;
    world.getPtr(enemy, component.motion.Velocity).value = .zero;
    world.getPtr(enemy, Actor).action = .idle;
    wander.target = wander.home;
    wander.moving = false;
    wander.waitTimer = encounter.cooldown;
    wander.stuckTimer = 0;
    return state.outcome;
}

pub fn draw() void {
    // 战斗期间外观固定，图集加载完成后只合成一次。
    if (playerPending and playerAtlas.isReady()) {
        zhu.batch.beginDraw(.all(0), .{ .target = &playerCanvas });
        _ = zhu.batch.useCamera(.window);
        state.avatar.drawPortrait(.zero, playerPortrait.size.x);
        for (playerIdle.clip) |frame| {
            const image = playerFrames.get(frame.index);
            state.avatar.draw(image.offset.sub(playerAtlas.offset), .{
                .pose = .{ .row = playerActor.frameRow() },
                .frame = frame.index,
                .size = image.size,
            });
        }
        zhu.batch.copyImage(playerCanvas.image, playerAtlas);
        playerPending = false;
        zhu.batch.beginTarget(clearColor, .{});
    } else {
        zhu.batch.beginDraw(clearColor, .{});
        _ = zhu.batch.useCamera(.window);
    }

    drawLayer(ground, 1);
    drawLayer(backdrop, 0.4);

    const count = state.unitCount(.enemy);
    for (0..count) |i| drawUnit(.enemy, i);
    for (0..state.unitCount(.party)) |i| drawUnit(.party, i);
    for (0..count) |i| {
        const pos = animation.position(&state, .enemy, i);
        const top = pos.addY(monster.offset.y);
        animation.drawBar(&state, i, top, menu.isTarget(.enemy, i));
    }
    animation.drawPopup(&state);
    menu.draw(&state);
}

fn drawUnit(side: State.Side, i: usize) void {
    const sprite, const frame = switch (side) {
        .enemy => .{ &monster, monsterFrames[i] },
        .party => .{ &sprites[i], sprites[i].animator.frameIndex() },
    };
    const pose = animation.pose(&state, side, i);
    var pos = animation.position(&state, side, i).add(pose.offset);
    const actor = state.order()[state.currentTurn];
    if (side == .party and actor.side == side and actor.index == i) {
        pos = pos.add(zhu.Vector2.xy(-12, -2).scale(focusTimer.ease(.quadOut)));
    }
    const targeted = menu.isTarget(side, i);
    if (animation.hp(&state, side, i) > 0) sprite.drawShadow(pos, targeted);
    const image = sprite.idle.image(sprite.row, frame) orelse playerFrames.get(frame);
    const origin = pos.add(sprite.offset);
    var option: zhu.batch.Option = .{
        .size = spriteSize,
        .scale = .all(pose.scale),
        .flip = .{ .x = sprite.flip },
        .radian = pose.rotation,
        .color = if (targeted) .rgb(255, 209, 107) else pose.color,
    };
    zhu.batch.drawImage(image, origin, option);
    // 教程乘色超过 1 的部分仍需乘贴图原色，不能用固定加色代替。
    if (pose.extraTint) |tint| {
        const previous = zhu.batch.usePipeline(additive);
        defer _ = zhu.batch.usePipeline(previous);
        option.color = tint;
        zhu.batch.drawImage(image, origin, option);
    }
}

fn drawLayer(image: zhu.Image, vertical: f32) void {
    const screen = zhu.camera.size();
    const ratio = image.size.div(screen);
    const crop = screen.scale(@min(ratio.x, ratio.y));
    const source = image.rect().place(crop, .xy(0.5, vertical));
    zhu.batch.drawImage(image.sub(source), .zero, .{ .size = screen });
}
