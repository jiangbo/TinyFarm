const std = @import("std");
const zhuBuild = @import("zhuyu");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const embedAssets = b.option(bool, "pack", "Embed the asset pack") orelse false;
    const zhuyu = b.dependency("zhuyu", .{
        .target = target,
        .optimize = optimize,
        .assets = b.path("assets/assets.zon"),
        .trim = true,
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
    mod.addAnonymousImport("font", .{
        .root_source_file = b.path("assets/font.zon"),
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

    try zhuBuild.assets.addStep(b, zhuyu, .{});
}
