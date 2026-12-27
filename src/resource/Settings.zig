const std = @import("std");
const zhu = @import("zhu");

const Settings = @This();
const Language = zhu.i18n.Language;

comptime {
    for (std.enums.values(Language)) |language| {
        std.debug.assert(@tagName(language).len == 2);
    }
}

pub const Battle = struct {
    showDamagePopup: bool = true,
    showEnemyHpBar: bool = true,
    cursorMemory: bool = true,
    speedIndex: u2 = 0,

    pub fn animationSpeed(self: Battle) f32 {
        const speeds = [_]f32{ 1, 1.5, 2, 3 };
        return speeds[self.speedIndex];
    }
};

const version = 0;
const Global = struct {
    battle: Battle = .{},
    music: f32 = 1,
    sound: f32 = 1,
    language: [2]u8 = @splat(0),
};

battle: Battle = .{},
music: f32 = 1,
sound: f32 = 1,
/// 游戏内时钟的推进倍率，1 表示正常速度。
timeScale: f32 = 1,
/// 随身灯的手动开关，实际亮灭由灯光系统决定。
lightOn: bool = false,

fn readGlobal() !Global {
    var file = try zhu.save.open("settings.bin");
    defer file.deinit();
    if (file.version != version) return error.UnsupportedVersion;
    return file.read(Global);
}

pub fn load() Settings {
    const global = readGlobal() catch Global{};
    if (std.meta.stringToEnum(Language, &global.language)) |saved| {
        zhu.i18n.language = saved;
    }
    zhu.music.setVolume(global.music);
    zhu.sound.setVolume(global.sound);
    return .{
        .music = global.music,
        .sound = global.sound,
        .battle = global.battle,
    };
}

pub fn setBattle(self: *Settings, battle: Battle) void {
    self.battle = battle;
    self.save();
}

pub fn changeLanguage(self: *Settings, forward: bool) void {
    const languages = std.enums.values(Language);
    const current: usize = @backingInt(zhu.i18n.language);
    const step = if (forward) 1 else languages.len - 1;
    zhu.i18n.language = languages[(current + step) % languages.len];
    self.save();
}

pub fn setMusicVolume(self: *Settings, volume: f32) void {
    const next = std.math.clamp(volume, 0, 1);
    if (self.music == next) return;
    self.music = next;
    zhu.music.setVolume(self.music);
    self.save();
}

pub fn setSoundVolume(self: *Settings, volume: f32) void {
    const next = std.math.clamp(volume, 0, 1);
    if (self.sound == next) return;
    self.sound = next;
    zhu.sound.setVolume(self.sound);
    self.save();
}

fn save(self: *const Settings) void {
    const global: Global = .{
        .battle = self.battle,
        .music = self.music,
        .sound = self.sound,
        .language = @tagName(zhu.i18n.language)[0..2].*,
    };
    zhu.save.write("settings.bin", global, .{ .version = version }) catch |err| {
        std.log.err("save settings failed: {}", .{err});
    };
}
