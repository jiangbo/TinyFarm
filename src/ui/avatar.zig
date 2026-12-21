const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const Avatar = @import("../resource.zig").Avatar;
const widget = zhu.extend.widget;
const Button = widget.Button;
const Slot = Avatar.Slot;

const Mode = enum { create, closet };
const Result = enum { confirm, cancel };
const Style = struct {
    normal: Button.Style,
    hover: Button.Style,
    pressed: Button.Style,
};

const AvatarView = struct {
    overlay: zhu.Color,
    panel: widget.Panel,
    title: widget.Label,
    subtitle: widget.Label,
    preview: zhu.Rect,
    small: zhu.text.Option,
    border: zhu.Color,
    name: struct {
        label: zhu.Vector2,
        box: zhu.Rect,
        background: zhu.Color,
        focusBorder: zhu.Color,
        padding: zhu.Vector2,
        rightPadding: f32,
        cursorHeight: f32,
    },
    portraitBox: zhu.Rect,
    portrait: zhu.Vector2,
    card: widget.Panel,
    row: struct {
        top: f32,
        bottom: f32,
        arrowSize: zhu.Vector2,
        arrows: [2]struct { x: f32, style: Style },
        label: zhu.Vector2,
        value: zhu.Vector2,
        count: widget.Label,
    },
    action: Style,
    actions: [4]struct { rect: zhu.Rect, label: zhu.i18n.Name },
};

const layout: AvatarView = @import("avatar.zon");
const maxButtons = std.enums.values(Slot).len * 2 + layout.actions.len;

var origin: zhu.Vector2 = undefined;
var mode: Mode = undefined;
// 创建角色和衣柜共用草稿，只有确认时才写回玩家数据。
var draft: Avatar = .{};
const player = @import("../config.zig").player;
// 标题页还没有玩家实体，预览独立播放待机动画。
var preview = player.animations.idle.?.animator();
var buttons: [maxButtons]Button = undefined;
var group: widget.ButtonGroup = undefined;
var editing = false;
var nameClick: widget.Click = .{};

fn slots() []const Slot {
    // 性别排在第一项，衣柜跳过这一行。
    const all = std.enums.values(Slot);
    return if (mode == .create) all else all[1..];
}

fn rowY(i: usize) f32 {
    const row = &layout.row;
    const intervals: f32 = @floatFromInt(slots().len - 1);
    const step = (row.bottom - row.top) / intervals;
    return row.top + @round(@as(f32, @floatFromInt(i)) * step);
}

fn button(index: usize, rect: zhu.Rect, style: Style) Button {
    return .{
        .event = @intCast(index),
        .shape = .{ .rect = rect },
        .normal = style.normal,
        .hover = style.hover,
        .pressed = style.pressed,
    };
}

pub fn open(world: *const ecs.World, entry: Mode) void {
    mode = entry;
    draft = if (mode == .create) .{} else world.getResource(Avatar).*;
    if (entry == .create) setName(zhu.i18n.get(.@"actor.player.name"));
    editing = false;
    nameClick = .{};
    preview.reset();
    origin = zhu.camera.place(layout.panel.size, .center);
    const size = layout.row.arrowSize;
    for (slots(), 0..) |_, i| {
        const y = rowY(i) - size.y / 2;
        for (&layout.row.arrows, 0..) |*arrow, j| {
            const index = 2 * i + j;
            buttons[index] = button(index, .init(.xy(arrow.x, y), size), arrow.style);
        }
    }
    const start = slots().len * 2;
    for (layout.actions, 0..) |action, i| {
        buttons[start + i] = button(start + i, action.rect, layout.action);
        buttons[start + i].label = .{ .name = action.label };
    }
    group = .{
        .items = buttons[0 .. start + layout.actions.len],
        .columns = 2,
        .selected = start,
        .hoverSound = .{ .name = .hover },
        .clickSound = .{ .name = .click },
    };
}

fn setName(text: []const u8) void {
    var name: [64]u8 = @splat(0);
    @memcpy(name[0..text.len], text);
    draft.name = name;
}

fn editName() void {
    var len = std.mem.sliceTo(&draft.name, 0).len;
    for (zhu.window.textEvents.items) |event| switch (event) {
        .backspace => {
            if (len == 0) continue;
            // 从末尾退到 UTF-8 码点的首字节，避免只删掉多字节字符的一部分。
            len -= 1;
            while (len > 0 and draft.name[len] & 0xc0 == 0x80) len -= 1;
            @memset(draft.name[len..], 0);
        },
        .char => |cp| {
            if (cp < 32 or cp == 127) continue;
            const text = draft.name[0..len];
            const count = std.unicode.utf8CountCodepoints(text) catch unreachable;
            if (count >= 16) continue;
            len += std.unicode.utf8Encode(cp, draft.name[len..]) catch continue;
        },
    };
}

pub fn update(world: *ecs.World, delta: f32) ?Result {
    _ = preview.update(delta);
    const Nav = widget.ButtonGroup.Nav;
    if (mode == .create) {
        if (nameClick.update(layout.name.box.offset(origin), .release)) {
            editing = true;
            return null;
        }
        if (zhu.key.pressed(.TAB)) {
            editing = !editing;
            return null;
        }
        if (editing) {
            // 编辑名字时，确认和取消键只结束输入，保留当前草稿。
            if (zhu.key.anyReleased(&.{ .ENTER, .ESCAPE, .PAD_EAST })) {
                editing = false;
                return null;
            }
            editName();
        }
    }
    const nav = if (editing) Nav.none else Nav.read(.press);
    if (!editing and Nav.triggered(.cancel, .release)) return .cancel;
    const event = group.update(origin, .{ .nav = nav, .selectOnHover = true }) orelse
        return null;
    editing = false;
    // 每行的左右箭头占两个连续编号，之后的编号对应底部操作按钮。
    const start = slots().len * 2;
    if (event < start) {
        const slot = slots()[event / 2];
        const count: u8 = @intCast(Avatar.variants.get(slot).len);
        const index = draft.choices.getPtr(slot);
        const step = if (event % 2 == 0) count - 1 else 1;
        index.* = (index.* + step) % count;
        return null;
    }
    switch (event - start) {
        0 => for (slots()) |slot| {
            const count = Avatar.variants.get(slot).len;
            draft.choices.set(slot, zhu.random.int(u8, 0, @intCast(count)));
        },
        1 => draft.choices = .initFill(0),
        2 => {
            const name = std.mem.trim(u8, std.mem.sliceTo(&draft.name, 0), " ");
            if (name.len == 0) {
                setName(zhu.i18n.get(.@"actor.player.name"));
            } else setName(name);
            world.getResource(Avatar).* = draft;
            return .confirm;
        },
        3 => return .cancel,
        else => unreachable,
    }
    return null;
}

fn part(comptime key: []const u8) []const u8 {
    if (comptime std.ascii.isDigit(key[0])) return key;
    if (comptime std.mem.eql(u8, key, "none")) {
        return zhu.i18n.get(.@"appearance.variant.none");
    }
    return zhu.i18n.get(@field(zhu.i18n.Name, "appearance.variant_part." ++ key));
}

fn label(comptime slot: Slot, index: u8, buf: []u8) []const u8 {
    inline for (comptime Avatar.variants.get(slot), 0..) |key, i| {
        if (index == i) {
            const split = comptime std.mem.indexOfScalar(u8, key, '/');
            const slash = split orelse return part(key);
            return zhu.i18n.format(buf, .@"appearance.variant.join", .{
                .left = part(key[0..slash]),
                .right = part(key[slash + 1 ..]),
            });
        }
    }
    unreachable;
}

fn drawName() void {
    const field = layout.name;
    const box = field.box.offset(origin);
    zhu.text.drawI18n(.@"appearance.name_label", origin.add(field.label), layout.small);
    zhu.batch.drawShape(box, .{ .color = field.background });
    const edge = if (editing) field.focusBorder else layout.border;
    zhu.batch.drawRectBorder(box, .{ .color = edge });

    const name = std.mem.sliceTo(&draft.name, 0);
    const width = zhu.text.measure(name, layout.small).x;
    const available = box.size.x - field.padding.x - field.rightPadding;
    const scroll = @max(0, width - available);
    const pos = box.min.add(field.padding).addX(-scroll);
    const old = zhu.batch.useScissor(box);
    defer _ = zhu.batch.useScissor(old);
    zhu.text.draw(name, pos, layout.small);
    if (editing) {
        const end = pos.addX(width);
        zhu.batch.drawLine(end, end.addY(field.cursorHeight), .{
            .color = layout.small.color,
        });
    }
}

pub fn draw() void {
    zhu.batch.drawShape(zhu.camera.windowRect(), .{ .color = layout.overlay });
    layout.panel.draw(origin);
    draft.draw(origin.add(layout.preview.min), .{
        .frame = preview.frameIndex(),
        .size = layout.preview.size,
    });
    const title: zhu.i18n.Name = switch (mode) {
        .create => .@"appearance.title.new_game",
        .closet => .@"appearance.title.closet",
    };
    layout.title.drawI18n(title, origin);
    if (mode == .create) drawName() else layout.subtitle.draw(origin);

    const portraitBox = layout.portraitBox.offset(origin);
    zhu.batch.drawRectBorder(portraitBox, .{ .color = layout.border });
    draft.drawPortrait(origin.add(layout.portrait));
    layout.card.draw(origin);
    group.draw(origin);
    const row = &layout.row;
    for (slots(), 0..) |slot, i| {
        const pos = origin.addY(rowY(i));
        const index = draft.choices.get(slot);
        var buf: [96]u8 = undefined;
        switch (slot) {
            inline else => |key| {
                const id = @field(zhu.i18n.Name, "appearance.slot." ++ @tagName(key));
                zhu.text.drawI18n(id, pos.add(row.label), layout.small);
                const value = label(key, index, &buf);
                const option = layout.small.with(.anchor, .center);
                zhu.text.draw(value, pos.add(row.value), option);
            },
        }
        const count = Avatar.variants.get(slot).len;
        row.count.drawFmt("{d}/{d}", .{ index + 1, count }, pos);
    }
}
