const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("component.zig");
const resource = @import("resource.zig");

const World = ecs.World;
const Position = component.Position;
const Render = component.render.Render;
const Sprite = component.render.Sprite;
const Hidden = component.render.Hidden;
const Target = component.ui.Target;
const Player = component.actor.Player;
const Point = component.light.Point;
const Spot = component.light.Spot;
const Emissive = component.light.Emissive;
const Enabled = component.light.Enabled;

var canvas: zhu.graphics.RenderTarget = .{};
var lightCanvas: zhu.graphics.RenderTarget = .{};
const gradientImage = zhu.image(.@"custom/gradient.png").withFilter(.linear);
const glowImage = zhu.image(.@"custom/light.png").withFilter(.linear);
const spotImage = zhu.image(.@"custom/spot.png").withFilter(.linear);
const mapImage = zhu.assets.staticAtlas();

pub fn init() void {
    const size = zhu.camera.size();
    canvas = zhu.graphics.createRenderTarget(size, .nearest);
    lightCanvas = zhu.graphics.createRenderTarget(size, .nearest);
    const mul = zhu.graphics.createQuadPipeline(.multiply);
    zhu.setViewPipeline(lightCanvas.image.view, mul);
}

pub fn deinit() void {
    canvas.deinit();
    lightCanvas.deinit();
}

pub fn update(world: *World, gpa: std.mem.Allocator) void {
    const current = world.getResource(resource.Map);
    current.updateGround(gpa);
}

pub fn draw(world: *const World) void {
    const clock = world.getResource(resource.Clock);
    const current = world.getResource(resource.Map);
    const hour = clock.hourOfDay();
    const ambient = current.props.ambient;
    const morning = hour < 12;
    var sun: f32 = 0;
    if (current.props.outdoor) {
        const peak: f32 = if (morning) 6 else 18;
        const sunlight = @max(0, 1 - @abs(hour - peak) / 2);
        sun = 0.3 * zhu.ease.smoothstep(sunlight);
    }

    // 将部分环境光移到渐变上，亮侧仍接近原来的亮度。
    zhu.batch.beginDraw(ambient.mix(.black, sun), .{ .target = &lightCanvas });
    if (sun > 0) zhu.batch.drawCamera(gradientImage, .zero, .window, .{
        .size = lightCanvas.image.size,
        .flip = .{ .x = !morning },
        .color = .all(0),
        .addColor = ambient.scaleAlpha(sun),
    });

    drawLights(world);

    const defaultBackground = zhu.Color.rgb(64, 144, 215);
    const clearColor = current.props.backgroundColor orelse defaultBackground;
    zhu.batch.beginTarget(clearColor, .{ .target = &canvas });
    current.drawBack(mapImage);
    current.drawGround();
    drawSprites(world);
    current.drawFront(mapImage);
    drawTarget(world, current.grid.cellSize());
    zhu.batch.drawCamera(lightCanvas.image, .zero, .window, .{});
    drawEmissive(world);

    zhu.batch.beginTarget(clearColor, .{});
    _ = zhu.batch.useCamera(.window);
    zhu.batch.drawImage(canvas.image, .zero, .{});
}

fn drawSprites(world: *const World) void {
    const view = zhu.camera.worldRect();
    const player = world.current(Player);
    var query = world.queryBy(Render, .{ Position, Sprite }, .{Hidden});
    while (query.next()) |row| {
        const render = row.get(Render);
        const position = row.get(Position);
        const sprite = row.get(Sprite);

        const spriteSize = sprite.size orelse sprite.image.size;
        const spritePosition = position.add(sprite.offset);
        const spriteRect = zhu.Rect.init(spritePosition, spriteSize);
        if (view.overlapArea(spriteRect) == null) continue;
        // 主角用精灵矩形做可见性判断，到这里再按当前外观逐层绘制。
        if (row.entity == player) {
            const avatar = world.getResource(resource.Avatar);
            const pose = world.get(row.entity, component.actor.Pose);
            const animator = world.get(row.entity, zhu.Animator);
            avatar.draw(spritePosition, .{
                .pose = pose,
                .frame = animator.frameIndex(),
                .size = spriteSize,
                .color = render.color,
            });
            continue;
        }
        zhu.batch.drawImage(sprite.image, spritePosition, .{
            .size = sprite.size,
            .color = render.color,
            .flip = .{ .x = sprite.flip },
        });
    }
}

fn drawTarget(world: *const World, cellSize: zhu.Vector2) void {
    const target = world.get(Player, Target);
    if (!target.active) return;

    const rect = zhu.Rect.init(target.position, cellSize);
    zhu.batch.drawShape(rect, .{ .color = target.color });
}

fn drawLights(world: *const World) void {
    var points = world.query(.{ Position, Point, Enabled });
    while (points.next()) |row| {
        const position = row.get(Position);
        const point = row.get(Point);
        const center = position.add(point.offset);
        const alpha = std.math.clamp(point.intensity, 0, 1);
        drawGlow(center, point.radius * 2.0, point.color.scaleAlpha(alpha));
    }

    var spots = world.query(.{ Position, Spot, Enabled });
    while (spots.next()) |row| {
        const pos = row.get(Position);
        const spot = row.get(Spot);
        const alpha = std.math.clamp(spot.intensity, 0, 1);
        zhu.batch.drawImage(spotImage, pos, .{
            .size = .all(spot.radius * 2.0),
            .anchor = .center,
            .pivot = .center,
            .radian = spot.direction.atan2(),
            .color = .all(0),
            .addColor = spot.color.scaleAlpha(alpha),
        });
    }
}

fn drawEmissive(world: *const World) void {
    // 白块内部颜色一致，使用线性采样以便与光晕合批。
    const white = zhu.batch.getWhiteImage().withFilter(.linear);
    var query = world.query(.{ Position, Emissive, Enabled });
    while (query.next()) |row| {
        const pos = row.get(Position);
        const em = row.get(Emissive);
        const alpha = std.math.clamp(em.intensity, 0, 1);
        zhu.batch.drawImage(white, pos, .{
            .size = em.size,
            .color = .all(0),
            .addColor = em.color.scaleAlpha(alpha),
        });
        const center = pos.add(.xy(em.size.x * 0.5, em.size.y * 0.5));
        const glowSize = @max(em.size.x, em.size.y) + 22;
        drawGlow(center, glowSize, em.color.scaleAlpha(alpha * 0.35));
    }
}

fn drawGlow(center: zhu.Vector2, size: f32, color: zhu.Color) void {
    const position = center.add(.xy(-size * 0.5, -size * 0.5));
    zhu.batch.drawImage(glowImage, position, .{
        .size = .all(size),
        .color = .all(0),
        .addColor = color,
    });
}
