const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const resource = @import("../resource.zig");

const effect = @import("effect.zig");
const spawn = @import("spawn.zig");

const widget = zhu.extend.widget;

const Visual = zhu.motion.Visual;
const Sprite = spawn.Sprite;
const DamagePopup = spawn.DamagePopup;
const Color = zhu.Color;

// 预留区左半边放头像，右半边按两行两列放朝左的待机帧。
const playerAtlas = zhu.image(.ZhuYuReserved);
const playerParts = zhu.Sheet.init(playerAtlas, .all(64));
pub const playerPortrait = playerParts.get(0);
const playerFrames = zhu.Sheet.init(playerParts.get(1), .all(32));

const layout: struct {
    turnOrder: struct {
        position: zhu.Vector2,
        step: f32,
        frame: widget.Panel,
        actedTint: zhu.Color,
        koTint: zhu.Color,
        enemyBorder: zhu.Color,
        currentBorder: zhu.Color,
        currentOffset: zhu.Vector2,
        badge: widget.Panel,
        number: widget.Label,
    },
} = @import("render.zon");

var clearColor: zhu.Color = undefined;
var ground: zhu.Image = undefined;
var backdrop: zhu.Image = undefined;
var playerCanvas: zhu.graphics.RenderTarget = .{};
var pendingAvatar: ?resource.Avatar = null;

pub fn init() void {
    std.debug.assert(!playerCanvas.image.isValid());
    ground = zhu.assets.loadImage(.battleGround, .{});
    backdrop = zhu.assets.loadImage(.battleBackdrop, .{});
    playerCanvas = zhu.graphics.createRenderTarget(playerAtlas.size, .nearest);
}

pub fn deinit() void {
    std.debug.assert(playerCanvas.image.isReady());
    playerCanvas.deinit();
}

pub fn enter(avatar: resource.Avatar, color: Color) void {
    pendingAvatar = avatar;
    clearColor = color;
}

pub fn draw(world: *const ecs.World) void {
    // 战斗期间外观固定，图集加载完成后只合成一次。
    if (pendingAvatar != null and playerAtlas.isReady()) {
        const avatar = pendingAvatar.?;
        zhu.batch.beginDraw(.all(0), .{ .target = &playerCanvas });
        _ = zhu.batch.useCamera(.window);
        avatar.drawPortrait(.zero, playerPortrait.size.x);
        for (Sprite.player.idle.clip) |frame| {
            const image = playerFrames.get(frame.index);
            avatar.draw(image.offset.sub(playerAtlas.offset), .{
                .pose = .{ .row = Sprite.player.row },
                .frame = frame.index,
                .size = image.size,
            });
        }
        zhu.batch.copyImage(playerCanvas.image, playerAtlas);
        pendingAvatar = null;
        zhu.batch.useTarget(clearColor, .{});
    } else {
        zhu.batch.beginDraw(clearColor, .{});
        _ = zhu.batch.useCamera(.window);
    }

    drawLayer(ground, 1);
    drawLayer(backdrop, 0.4);

    const enemies, _ = world.slice(spawn.Enemy);
    const members, _ = world.slice(resource.Party.ActorId);
    for (enemies) |entity| drawUnit(world, entity);
    for (members) |entity| drawUnit(world, entity);
    effect.draw();
    drawHealthBars(world);
    drawPopups(world);
    drawTurnOrder(world);
}

fn drawUnit(world: *const ecs.World, entity: ecs.Entity) void {
    const sprite = world.getPtr(entity, Sprite);
    const visual = world.get(entity, Visual);
    const position = world.get(entity, component.Position);
    if (sprite.shadow != .hidden) drawShadow(sprite, position.add(visual.offset));
    const frame = sprite.animator.frameIndex();
    const image = sprite.idle.image(sprite.row, frame) orelse playerFrames.get(frame);
    zhu.batch.drawImage(image, position, visual.applyBatch(.{
        .offset = sprite.offset,
        .size = Sprite.size,
        .flip = .{ .x = sprite.flip },
    }));
}

fn drawShadow(sprite: *const Sprite, position: zhu.Vector2) void {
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

    if (sprite.shadow == .highlighted) {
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

fn drawHealthBars(world: *const ecs.World) void {
    const target = world.current(spawn.Targeted);
    var query = world.query(.{ spawn.HealthBar, component.Position });
    while (query.next()) |row| {
        const bar = row.get(spawn.HealthBar);
        const alpha = @min(1, bar.remaining / spawn.HealthBar.fadeTime);
        const top = row.get(component.Position).addY(bar.offsetY);
        const rect = zhu.Rect.init(top.add(.xy(-16, -5)), .xy(32, 5));
        var border = Color.rgba(5, 8, 10, 217);
        if (row.entity == target) border = .rgb(255, 235, 122);
        zhu.batch.drawShape(rect, .{ .color = border.scaleAlpha(alpha) });

        var fill = rect.pad(.all(1));
        const background = Color.rgba(5, 6, 8, 158);
        zhu.batch.drawShape(fill, .{ .color = background.scaleAlpha(alpha) });
        const ratio = bar.ratio;
        if (ratio <= 0) continue;
        fill.size.x *= ratio;
        var color = Color.rgb(56, 219, 82);
        if (ratio <= 0.5) color = .rgb(250, 199, 56);
        if (ratio <= 0.25) color = .rgb(242, 46, 36);
        zhu.batch.drawShape(fill, .{ .color = color.scaleAlpha(alpha) });
    }
}

fn drawPopups(world: *const ecs.World) void {
    const components = .{ DamagePopup, component.Position, Visual };
    var query = world.queryBy(zhu.Timer, components, .{});
    while (query.next()) |row| {
        const popup, const anchor, const visual = row.gets(components);
        const option = visual.applyText(.{
            .anchor = .center,
            .color = popup.color,
            .scale = zhu.text.sizeToScale(20),
            .shadow = .{ .color = .rgba(5, 5, 8, 199) },
        });
        zhu.text.draw(popup.buffer[0..popup.len], anchor, option);
    }
}

fn drawTurnOrder(world: *const ecs.World) void {
    const style = layout.turnOrder;
    var pos = style.position;
    const actor = world.current(spawn.Turn);
    var acted = actor != null;
    const order, _ = world.slice(spawn.Turn);
    for (order) |entity| {
        const enemy = world.get(entity, ?spawn.Enemy);
        var frame = style.frame;
        const isCurrent = entity == actor;
        if (isCurrent) acted = false;
        const origin = if (isCurrent) pos.add(style.currentOffset) else pos;
        var tint: Color = .white;
        const vitals = world.get(entity, spawn.Vitals);
        if (vitals.displayHp <= 0) {
            tint = style.koTint;
        } else if (acted) {
            tint = style.actedTint;
        } else if (isCurrent) {
            frame.paint.border.?.color = style.currentBorder;
        } else if (enemy != null) {
            frame.paint.border.?.color = style.enemyBorder;
        }
        frame.draw(origin);
        const portrait = frame.rect(origin).pad(.all(frame.paint.border.?.width));
        const image = world.get(entity, spawn.Portrait).image;
        zhu.batch.drawImageRect(image, portrait, .{ .color = tint });
        if (enemy) |monster| {
            const badge = style.badge;
            badge.draw(origin);
            const center = badge.rect(origin).center();
            style.number.drawFmt("{d}", .{monster.number}, center);
        }
        pos = pos.addX(style.step);
    }
}
