const std = @import("std");
const zhuBuild = @import("zhuyu");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const embedAssets = b.option(bool, "pack", "Embed the asset pack") orelse false;
    const zhuyu = b.dependency("zhuyu", .{
        .target = target,
        .optimize = optimize,
        .atlas = b.path("src/zon/atlas.zon"),
        .action = b.addWriteFiles().add("action.zon",
            \\.{
            \\    .left = .{ .A, .LEFT, .PAD_LEFT },
            \\    .right = .{ .D, .RIGHT, .PAD_RIGHT },
            \\    .up = .{ .W, .UP, .PAD_UP },
            \\    .down = .{ .S, .DOWN, .PAD_DOWN },
            \\    .pause = .{ .P, .ESCAPE, .PAD_START },
            \\    .cancel = .{ .ESCAPE, .P, .PAD_EAST },
            \\    .interact = .{ .F, .PAD_SOUTH },
            \\    .tool = .{ .G, .PAD_WEST },
            \\    .use_item = .{ .U, .PAD_SOUTH },
            \\    .light = .{ .L, .PAD_EAST },
            \\    .inventory = .{ .I, .PAD_NORTH },
            \\    .hotbar = .{ .TAB, .PAD_BACK },
            \\    .hotbar_prev = .{.PAD_LB},
            \\    .hotbar_next = .{.PAD_RB},
            \\    .hotbars = .{ ._1, ._2, ._3, ._4, ._5, ._6, ._7, ._8, ._9, ._0 },
            \\}
        ),
    });
    const migu = b.dependency("migu", .{
        .target = target,
        .optimize = optimize,
    });
    const mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .strip = optimize != .debug,
        .imports = &.{
            .{ .name = "ecs", .module = migu.module("ecs") },
            .{ .name = "zhu", .module = zhuyu.module("zhu") },
        },
    });
    const options = b.addOptions();
    options.addOption(bool, "embedAssets", embedAssets);
    mod.addOptions("options", options);
    if (embedAssets) {
        const pack = zhuBuild.pack.addStep(b, zhuyu, .{});
        mod.addAnonymousImport("assets.pack", .{ .root_source_file = pack });
    }

    try zhuBuild.package.addStep(b, zhuyu, .{
        .module = mod,
        .name = "tinyfarm",
        .bundleId = "io.github.jiangbo.tinyfarm",
        .label = "迷你农场",
        .assets = if (embedAssets) null else b.path("assets"),
        .icon = b.path("raw-assets/custom/icon.png"),
        .iconIndexed = true,
        .macosIconMax = .px256,
        .versionName = @import("build.zig.zon").version,
        .webShell = b.path("index.html"),
    });

    const tests = b.addTest(.{ .name = "tests", .root_module = mod });
    zhuBuild.setLibC(zhuyu, tests);
    const runTests = b.addRunArtifact(tests);
    b.step("test", "Run farm tests").dependOn(&runTests.step);

    try zhuBuild.font.addStep(b, zhuyu, .{
        .font = "raw-assets/fonts/VonwaonBitmap-16px.ttf",
        .input = "src",
        .size = 16,
        .maxSize = 1024,
        .fixed = true,
    });
    zhuBuild.tiled.addStep(b, zhuyu, .{
        .input = "raw-assets",
        .format = .zlib,
        .terrain = true,
        .tileSetDir = "maps",
    });
    zhuBuild.audio.addStep(b, zhuyu, .{ .rate = 11025, .quality = 0 });
    zhuBuild.atlas.addStep(b, zhuyu, .{
        .input = "raw-assets",
        .include = &.{
            "custom/circle.png",
            "custom/gradient.png",
            "custom/light.png",
            "custom/spot.png",
            "textures/",
            "farm-rpg/",
        },
        .exclude = &.{
            "textures/BattleBg/",
            "textures/UI/circle.png",
            "textures/UI/farm-rpg-bg.png",
            // 暂未使用的素材，后续按功能逐步恢复。
            "textures/UI/pixel_style4.png",
            "farm-rpg/Character and Portrait/Character/PNG/",
            "farm-rpg/Character and Portrait/Character/Pre-made/Josh/",
            "farm-rpg/Character and Portrait/Character/Pre-made/Manu/",
            "farm-rpg/Character and Portrait/Character/Pre-made/Tori/",
            "farm-rpg/Character and Portrait/Portrait/",
            "farm-rpg/Enemy/",
            "farm-rpg/Icons/Weapons/Books and Potions/",
            "farm-rpg/Icons/Weapons/RPG/1.png",
            "farm-rpg/Icons/Weapons/RPG/3.png",
            "farm-rpg/UI/Bars.png",
            "farm-rpg/UI/Inventory/Slot Armor.png",
        },
        .fixed = true,
        .mergeFont = true,
    });
    try zhuBuild.copy.addStep(b, zhuyu, .{ .items = &.{
        .{
            .src = "raw-assets/textures/UI/farm-rpg-bg.png",
            .dst = "assets/farm-rpg-bg.png",
            .pngquant = .{},
        },
        .{ .src = "raw-assets/custom/cursor.png", .dst = "assets/cursor.png" },
    } });
    zhuBuild.icon.addStep(b, zhuyu, .{
        .input = b.path("raw-assets/custom/icon.png"),
        .output = "assets/icon.ico",
    });
}
