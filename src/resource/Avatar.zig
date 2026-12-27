const std = @import("std");
const zhu = @import("zhu");
const config = @import("../config.zig");
const Pose = @import("../component.zig").actor.Pose;
const Avatar = @This();

pub const Slot = enum { gender, skin, eyes, clothes, hair, acc };

name: [64]u8 = @splat(0),
/// 存档保存每个部位在 variants 中的下标，调整选项顺序会改变旧角色的外观。
choices: std.EnumArray(Slot, u8) = .initFill(0),

pub fn playerName(self: *const Avatar) []const u8 {
    const value = std.mem.sliceTo(&self.name, 0);
    if (value.len != 0) return value;
    return zhu.i18n.get(.@"actor.player.name");
}

pub fn memberName(self: *const Avatar, id: config.Actor.Id) []const u8 {
    if (id == .player) return self.playerName();
    return zhu.i18n.get(config.Actor.get(id).name);
}

pub const variants = std.EnumArray(Slot, []const []const u8).init(.{
    .gender = &.{ "male", "female" },
    .skin = &.{ "1", "2", "3", "4" },
    .eyes = &.{ "blue", "brown", "green", "black" },
    .clothes = &.{
        "farm/blue",
        "farm/green",
        "farm/pink",
        "farm/purple",
        "farm/red",
    },
    .hair = &.{
        "standard/brown",
        "standard/black",
        "standard/blonde",
        "standard/ginger",
        "fawn/black",
        "fawn/blonde",
        "fawn/brown",
        "fawn/ginger",
        "iridessa/black",
        "iridessa/blonde",
        "iridessa/brown",
        "iridessa/ginger",
        "josh/black",
        "josh/blonde",
        "josh/brown",
        "josh/ginger",
        "lyria/black",
        "lyria/blonde",
        "lyria/brown",
        "lyria/ginger",
        "sebastian/black",
        "sebastian/blonde",
        "sebastian/brown",
        "sebastian/ginger",
        "silvermist/black",
        "silvermist/blonde",
        "silvermist/brown",
        "silvermist/ginger",
    },
    .acc = &.{
        "none",
        "farm",
        "pirate",
        "wizard",
        "leprechaun",
        "frog",
        "chicken",
        "cook",
        "cow",
        "deer",
        "pirate_eyepatch",
        "santa_hat",
        "beard/black",
        "beard/blonde",
        "beard/brown",
        "beard/ginger",
        "butterfly/blue",
        "butterfly/green",
        "butterfly/pink",
        "butterfly/purple",
        "butterfly/red",
        "elf/1",
        "elf/2",
        "elf/3",
        "elf/4",
    },
});

fn layers(
    comptime prefix: []const u8,
    comptime names: []const []const u8,
) [names.len]zhu.Frames {
    var result: [names.len]zhu.Frames = undefined;
    for (names, 0..) |name, i| {
        result[i] = zhu.frames(@field(zhu.Frames.Name, prefix ++ name));
    }
    return result;
}

const Body = struct {
    skin: [variants.get(.skin).len]zhu.Frames,
    eyes: [variants.get(.gender).len][variants.get(.eyes).len]zhu.Frames,
    clothes: [variants.get(.clothes).len]zhu.Frames,
    hair: [variants.get(.hair).len]zhu.Frames,
    acc: [variants.get(.acc).len - 1]zhu.Frames,

    fn init(comptime action: []const u8) Body {
        return .{
            .skin = layers(action ++ "/skin/", variants.get(.skin)),
            .eyes = .{
                layers(action ++ "/eyes/male/", variants.get(.eyes)),
                layers(action ++ "/eyes/female/", variants.get(.eyes)),
            },
            .clothes = layers(action ++ "/clothes/", variants.get(.clothes)),
            .hair = layers(action ++ "/hair/", variants.get(.hair)),
            .acc = layers(action ++ "/acc/", variants.get(.acc)[1..]),
        };
    }
};

// 同一动作的所有外观组合共用这组分层素材。
const bodies = struct {
    const idle = Body.init("idle");
    const walk = Body.init("walk");
    const hoe = Body.init("hoe");
    const axe = Body.init("axe");
    const watering = Body.init("watering");
    const planting = Body.init("planting");
};

pub const Option = struct {
    pose: Pose = .{},
    frame: u32,
    size: zhu.Vector2,
    color: zhu.Color = .white,
};

pub fn draw(self: Avatar, pos: zhu.Vector2, option: Option) void {
    const action = option.pose.action;
    // 镐和锄头共用身体动作，镰刀和斧头也一样。工具图层按实际动作选择。
    const body = switch (action) {
        .idle => &bodies.idle,
        .walk => &bodies.walk,
        .hoe, .pickaxe => &bodies.hoe,
        .axe, .sickle => &bodies.axe,
        .watering => &bodies.watering,
        .planting => &bodies.planting,
        .sleep, .eat => unreachable,
    };
    const weapon: ?zhu.Frames = switch (action) {
        inline .hoe, .pickaxe, .axe, .sickle, .watering => |tool| blk: {
            const name = "weapon/" ++ @tagName(tool);
            break :blk zhu.frames(@field(zhu.Frames.Name, name));
        },
        else => null,
    };
    const c = self.choices;
    const skin = body.skin[c.get(.skin)];
    const acc = c.get(.acc);
    // 原图把四个朝向横向排成四段。row 选择方向段，所有图层共用段内帧号。
    const index = option.pose.row * (skin.columns / 4) + option.frame;
    const parts = [_]?zhu.Frames{
        skin,
        body.eyes[c.get(.gender)][c.get(.eyes)],
        body.clothes[c.get(.clothes)],
        body.hair[c.get(.hair)],
        if (acc == 0) null else body.acc[acc - 1],
        weapon,
    };
    for (parts) |part| {
        const frames = part orelse continue;
        zhu.batch.drawImage(frames.get(index), pos, .{
            .size = option.size,
            .color = option.color,
        });
    }
}

fn portraits(
    comptime path: []const u8,
    comptime names: []const []const u8,
) [names.len]zhu.Image {
    var result: [names.len]zhu.Image = undefined;
    for (names, 0..) |name, i| {
        const key = "portrait/" ++ path ++ "/" ++ name;
        result[i] = zhu.image(@field(zhu.Image.Name, key));
    }
    return result;
}

pub fn drawPortrait(self: Avatar, pos: zhu.Vector2, size: f32) void {
    const skins = comptime variants.get(.skin);
    const colors: []const []const u8 = &.{ "blue", "green", "pink", "purple", "red" };
    const skin = comptime [_][skins.len]zhu.Image{
        portraits("skin/male", skins), portraits("skin/female", skins),
    };
    const clothes = comptime [_][colors.len]zhu.Image{
        portraits("clothes/male", colors), portraits("clothes/female", colors),
    };
    const human = comptime portraits("ears/human", skins);
    const elf = comptime portraits("ears/elf", skins);
    const eyes = comptime portraits("eyes", variants.get(.eyes));
    const hair = comptime portraits("hair", variants.get(.hair));
    // 饰品 0 表示不佩戴，1 至 20 叠加在头像上，最后四项替换耳朵图层。
    const acc = comptime portraits("acc", variants.get(.acc)[1..21]);
    const c = self.choices;
    const gender = c.get(.gender);
    const tone = c.get(.skin);
    const item = c.get(.acc);
    const ears = if (item > acc.len) elf[item - acc.len - 1] else human[tone];
    const parts = [_]zhu.Image{
        skin[gender][tone], ears,               clothes[gender][c.get(.clothes)],
        eyes[c.get(.eyes)], hair[c.get(.hair)],
    };
    for (parts) |part| zhu.batch.drawImage(part, pos, .{ .size = .all(size) });
    if (item > 0 and item <= acc.len) {
        zhu.batch.drawImage(acc[item - 1], pos, .{ .size = .all(size) });
    }
}
