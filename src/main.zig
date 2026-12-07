const std = @import("std");
const zhu = @import("zhu");

const scene = @import("scene.zig");

var commandBuffer: [32]zhu.batch.Command = undefined;
var soundBuffer: [20]zhu.audio.Sound = undefined;
var keyboardTime: f32 = 0;

fn init(allocator: std.mem.Allocator) void {
    if (@import("options").embedAssets) {
        zhu.assets.addPack(@embedFile("assets.pack"), .raw) catch |err|
            zhu.panic("invalid assets pack: {}", .{err});
    }
    zhu.camera.main.snap = true;
    _ = zhu.loadAtlas(@import("zon/atlas.zon"), .{});
    zhu.batch.init(&commandBuffer, zhu.getImage("circle.png").?);
    zhu.audio.init(&soundBuffer, .{ .sampleRate = 11025 });

    var font: zhu.text.static.Font = @import("zon/font.zon");
    font.lineHeight += 2;
    zhu.text.static.initBitmap(font, .{});

    if (!zhu.isWeb) zhu.window.useWindowIcon("icon.ico");
    zhu.window.useCursor(.CUSTOM_1, "cursor.png", .{});

    scene.init(allocator);
}

fn frame(delta: f32) void {
    zhu.extend.debug.toggle(.X);

    const device = zhu.window.lastDevice;
    keyboardTime = if (device == .keyboard) keyboardTime + delta else 0;
    zhu.window.showCursor(switch (device) {
        .mouse => true,
        .keyboard => keyboardTime < 3,
        .touch, .gamepad => false,
    });
    scene.update(delta);

    scene.draw();
    if (zhu.extend.debug.enabled) drawDebug();
    zhu.batch.endDraw();
}

fn drawDebug() void {
    const stats = scene.world.stats();

    var entityBuffer: [32]u8 = undefined;
    var componentBuffer: [32]u8 = undefined;
    const entities = .{ stats.alive, stats.total };
    const rows = [_]zhu.extend.debug.Row{.{
        .label = "世界",
        .left = zhu.format(&entityBuffer, "实体 {}/{}", entities),
        .right = zhu.format(&componentBuffer, "组件 {}", .{stats.stores}),
    }};
    zhu.extend.debug.draw(.{ .extra = &rows });
}

fn deinit() void {
    scene.deinit();
}

pub fn main(initInfo: std.process.Init) void {
    zhu.setup(initInfo, .{ .storage = "farm" });
    zhu.window.run("迷你农场", .xy(1280, 720), .{
        .logicSize = .xy(640, 360),
        .scaleEnum = .fit,
        .gamepad = true,
        .callbacks = .{ .init = init, .frame = frame, .deinit = deinit },
    });
}

test {
    std.testing.refAllDecls(scene);
}
