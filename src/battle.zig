const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("component.zig");
const config = @import("config.zig");
const resource = @import("resource.zig");

const widget = zhu.extend.widget;
const Encounter = component.map.Encounter;
const Actor = component.actor.Actor;
const scale = 2;
const spriteSize = zhu.Vector2.all(32 * scale);
const Side = enum { enemy, party };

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

    fn member(id: resource.Party.ActorId) Sprite {
        const npc = switch (id) {
            .player => {
                const player = config.player;
                const actor: Actor = .{ .facing = .left, .rows = player.rows };
                return Sprite.init(actor, player.animations.idle.?, player.offset);
            },
            .lyria => config.characters.lyria,
            .tori => config.characters.tori,
        };
        const actor: Actor = .{ .facing = .left, .rows = npc.rows };
        return Sprite.init(actor, npc.animations.idle.?, npc.offset);
    }

    fn draw(self: *const Sprite, position: zhu.Vector2) void {
        const origin = position.add(self.offset);

        // 阴影以图片底边为基准，配置偏移使用屏幕像素。
        const foot = zhu.Vector2.xy(position.x, origin.y + spriteSize.y - 15);
        const shadowCenter = foot.add(self.shadowOffset);
        zhu.batch.drawImage(zhu.batch.getCircleImage(), shadowCenter, .{
            .anchor = .center,
            .size = .xy(32, 12),
            .color = .rgba(8, 13, 20, 102),
        });

        // 主角的动画只提供帧号，各外观图层由 Avatar 取图。
        const frame = self.animator.frameIndex();
        if (self.idle.image(self.row, frame)) |image| {
            zhu.batch.drawImage(image, origin, .{
                .size = spriteSize,
                .flip = .{ .x = self.flip },
            });
        } else {
            avatar.draw(origin, .{
                .pose = .{ .row = self.row },
                .frame = frame,
                .size = spriteSize,
            });
        }
    }
};

var clearColor: zhu.Color = undefined;
var ground: zhu.Image = undefined;
var backdrop: zhu.Image = undefined;
var monster: Sprite = undefined;
var monsterCount: usize = undefined;
var avatar: resource.Avatar = undefined;
var members: [resource.Party.maxSlots]Sprite = undefined;
var memberCount: usize = undefined;

// 临时返回按钮，正式战斗界面接入后移除。
var back: widget.Click = .{};

fn backRect() zhu.Rect {
    const size = zhu.Vector2.xy(112, 32);
    const origin = zhu.camera.place(size, .xy(0.5, 1));
    return .init(origin.addXY(0, -16), size);
}

pub fn init() void {
    ground = zhu.assets.loadImage(.battleGround, .{});
    backdrop = zhu.assets.loadImage(.battleBackdrop, .{});
}

pub fn enter(world: *const ecs.World, enemy: ecs.Entity) void {
    clearColor = world.getResource(resource.Map).clearColor();

    // 当前敌群只含一种怪物，全组同步播放待机动画。
    // 在角色副本上调整动作和朝向，保留地图上的巡逻状态。
    const troop = world.get(enemy, Encounter).troop;
    monsterCount = troop.count();
    var actor = world.get(enemy, Actor);
    actor.action = .idle;
    actor.facing = .right;
    const offset = world.get(enemy, component.render.Sprite).offset;
    monster = Sprite.init(actor, actor.animation(), offset);
    monster.shadowOffset = troop.enemy().visual.shadowOffset;

    // 按入战时已确认的外观和参战顺序展示队伍。
    avatar = world.getResource(resource.Avatar).*;
    const active = world.getResource(resource.Party).activeMembers();
    memberCount = active.len;
    for (active, 0..) |id, i| members[i] = Sprite.member(id);
}

pub fn update(world: *ecs.World, delta: f32) bool {
    _ = monster.animator.update(delta);
    for (members[0..memberCount]) |*member| _ = member.animator.update(delta);

    const nav = widget.Nav.read(.press);
    if (!back.update(backRect(), .release) and !nav.confirm and !nav.cancel) {
        return false;
    }

    // 临时返回按逃跑结算，敌人归位后等待冷却结束再巡逻。
    const enemy = world.takeCurrent(Encounter).?;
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
    return true;
}

pub fn draw() void {
    zhu.batch.beginDraw(clearColor, .{});
    _ = zhu.batch.useCamera(.window);

    drawLayer(ground, 1);
    drawLayer(backdrop, 0.4);

    for (0..monsterCount) |i| {
        monster.draw(formationPosition(.enemy, i, monsterCount));
    }
    for (members[0..memberCount], 0..) |*member, i| {
        member.draw(formationPosition(.party, i, memberCount));
    }

    const rect = backRect();
    const color: zhu.Color = if (back.pressed()) .rgb(25, 38, 44) else .rgb(42, 64, 70);
    zhu.batch.drawShape(rect, .{ .color = color, .border = .{ .width = 1 } });
    zhu.text.drawI18n(.@"common.back", rect.center(), .{ .anchor = .center });
}

fn formationPosition(side: Side, index: usize, count: usize) zhu.Vector2 {
    // 以队伍中点为原点，偶数人数时中心落在中间两人之间。
    // 两侧都从上往下排列，按索引绘制即可让下方角色遮住上方角色。
    const center = zhu.Vector2.xy(if (side == .party) 480 else 160, 172);
    const step: zhu.Vector2 = if (side == .party) .xy(18, 28) else .xy(-18, 30);
    const middle = @as(f32, @floatFromInt(count - 1)) * 0.5;
    const distance = @as(f32, @floatFromInt(index)) - middle;
    var position = center.add(step.scale(distance));
    position.y = std.math.clamp(position.y, 96, 226);
    return position;
}

fn drawLayer(image: zhu.Image, vertical: f32) void {
    const screen = zhu.camera.size();
    const ratio = image.size.div(screen);
    const crop = screen.scale(@min(ratio.x, ratio.y));
    const source = image.rect().place(crop, .xy(0.5, vertical));
    zhu.batch.drawImage(image.sub(source), .zero, .{ .size = screen });
}
