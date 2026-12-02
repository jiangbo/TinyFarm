const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const factory = @import("../factory.zig");
const item = @import("item.zig");
const Inventory = @import("../resource/Inventory.zig");
const Notice = @import("../resource/Notice.zig");

const ItemEnum = @import("../component.zig").item.ItemEnum;
const World = ecs.World;
const Update = union(enum) {
    closed,
    open: struct { canUse: bool, barVisible: bool },
};

var updatedFrame: u64 = 0;

pub fn reset() void {
    updatedFrame = 0;
    bag.menu = bag.zon.menu;
    bag.visible = false;
    bag.focus = null;
    bar.visible = true;
    bar.tipSlot = null;
    drag.reset();
}

pub fn update(world: *const World) Update {
    const inventory = world.getResourcePtr(Inventory).?;
    updateInput(world, inventory);
    if (!bag.visible) return .closed;
    return .{ .open = .{
        .canUse = bag.useSlot(inventory) != null,
        .barVisible = bar.visible,
    } };
}

fn updateInput(world: *const World, inventory: *Inventory) void {
    const frame = zhu.window.frameCount;
    if (frame != updatedFrame +% 1 or zhu.window.press.pressed) {
        bar.tipSlot = null;
    }
    updatedFrame = frame;

    // 1. 处理快捷栏的显示和选槽按键。
    bar.updateKeys(inventory);

    // 2. 处理背包开关，空闲时让背包按钮优先认领按压。
    if (bag.update(inventory)) return;

    // 3. 更新槽位手势或面板移动。
    if (drag.update(inventory)) return;

    if (zhu.action.pressed(.use_item)) {
        if (bag.useSlot(inventory)) |index| {
            useItem(inventory, world.getResourcePtr(Notice).?, index);
            return;
        }
    }

    // 4. 处理悬停和右键。
    const hit = hitAt(inventory.activePage, zhu.mouse.pos);
    if (hit != null) zhu.mouse.captured = true;
    if (!zhu.key.pressed(.MOUSE_RIGHT)) return;

    if (hit) |target| {
        const index = target.bagIndex(inventory) orelse return;
        useItem(inventory, world.getResourcePtr(Notice).?, index);
    } else if (!zhu.mouse.captured) inventory.activeHotbar = null;
}

pub fn draw(world: *const World) void {
    const inventory = world.getResourcePtr(Inventory).?;
    const active = drag.move.active();
    const showPreview = active and drag.move.started;
    const stack = if (showPreview) drag.currentStack(inventory) else null;
    const hidden = if (stack != null) drag.source else null;
    var hiddenBag: ?usize = null;
    var hiddenBar: ?usize = null;
    if (hidden) |slot| switch (slot) {
        .bag => |index| hiddenBag = index,
        .bar => |index| hiddenBar = index,
        else => unreachable,
    };
    if (bar.visible) bar.draw(inventory, hiddenBar);
    if (bag.visible) bag.draw(inventory, hiddenBag);
    if (stack) |value| {
        drag.draw(value);
        return;
    }
    if (active) return;
    if (updatedFrame != zhu.window.frameCount) return;

    const touch = zhu.window.key.mayNotHave;
    if (hitAt(inventory.activePage, zhu.mouse.pos)) |hover| {
        if ((hover != .bag or !touch) and drawTooltip(inventory, hover)) return;
    }
    if (bar.tipSlot) |slot| {
        if (drawTooltip(inventory, .{ .bar = slot })) return;
    }
    if (touch) bag.drawFocus(inventory);
}

fn drawTooltip(inventory: *const Inventory, hit: drag.Hit) bool {
    const index = hit.bagIndex(inventory) orelse return false;
    const stack = inventory.store.get(index) orelse return false;

    if (hit == .bar) {
        const centerX = bar.zon.slots[hit.bar].x + bar.zon.slotSize.x * 0.5;
        const above = bar.zon.position.add(.xy(centerX, 0));
        item.drawTooltip(stack.item, .{ .above = above });
    } else {
        item.drawTooltip(stack.item, .mouse);
    }
    return true;
}

fn hitAt(page: usize, pos: zhu.Vector2) ?drag.Hit {
    return bag.hitAt(page, pos) orelse bar.hitAt(pos);
}

fn useItem(inventory: *Inventory, notice: *Notice, index: usize) void {
    switch (inventory.useAt(index)) {
        .none => {},
        .full => notice.show("背包已满", .{}),
        .item => |value| notice.show("获得 {s} x{d}", .{
            factory.itemConfig(value.item).name,
            value.count,
        }),
    }
}

const bag = struct {
    const Button = enum { prev, next, close };

    const Zon = struct {
        imageId: zhu.graphics.ImageId,
        size: zhu.Vector2,
        pageCount: usize,
        slotSize: zhu.Vector2,
        slots: [20]zhu.Vector2,
        menu: zhu.widget.Menu,
        pageText: zhu.Vector2,
        panel: zhu.NineImage.Source,
        slot: zhu.NineImage.Source,
    };

    const zon: Zon = @import("bag.zon");
    const pageSize = zon.slots.len;
    const panelRect = zhu.Rect.init(.zero, zon.size);

    var visible: bool = false;
    var menu = zon.menu;
    var focus: ?usize = null;

    fn close() void {
        visible = false;
        focus = null;
        menu.reset();
        drag.cancel(.bag);
    }

    fn update(inventory: *Inventory) bool {
        if (zhu.action.pressed(.inventory)) {
            if (visible) close() else visible = true;
        }

        const canUseButtons = visible and !drag.move.active();
        if (!canUseButtons) return false;

        const page = inventory.activePage;
        const clicked = menu.updateEnum(Button, .{});
        if (clicked) |button| switch (button) {
            .prev => inventory.activePage -|= 1,
            .next => inventory.activePage = @min(page + 1, zon.pageCount - 1),
            .close => close(),
        };
        if (inventory.activePage != page) focus = null;
        if (clicked != null or menu.pressed != null) {
            zhu.mouse.captured = true;
            return true;
        }
        return false;
    }

    fn useSlot(inventory: *const Inventory) ?usize {
        if (!visible) return null;
        const index = focus orelse return null;
        if (index / pageSize != inventory.activePage) return null;
        const stack = inventory.store.get(index) orelse return null;
        return if (factory.itemConfig(stack.item).product != null) index else null;
    }

    fn draw(inventory: *Inventory, hidden: ?usize) void {
        const shift = drag.panelOffset();
        const origin = menu.position.add(shift);
        const previous = zhu.camera.useCustom(.windowAt(origin));
        defer _ = zhu.camera.useCustom(previous);

        const atlas = zhu.assets.getImage(zon.imageId).?;
        const panelImage = zhu.NineImage.from(atlas, zon.panel);
        const slotImage = zhu.NineImage.from(atlas, zon.slot);

        zhu.batch.drawNine(panelImage, panelRect);

        const first = inventory.activePage * pageSize;
        const selected = if (zhu.window.key.mayNotHave) focus else null;
        for (zon.slots, 0..) |offset, i| {
            const rect = zhu.Rect.init(offset, zon.slotSize);
            zhu.batch.drawNine(slotImage, rect);
            if (selected == first + i) {
                const sheet = zhu.assets.getImage(bar.zon.imageId).?;
                const frame = zhu.NineImage.from(sheet, bar.zon.selected);
                zhu.batch.drawNine(frame, rect);
            }
        }

        for (zon.slots, 0..) |offset, i| {
            const bagIndex = first + i;
            const slotRect = zhu.Rect.init(offset, zon.slotSize);
            const slot = inventory.store.get(bagIndex) orelse continue;
            if (hidden) |index| if (index == bagIndex) continue;

            item.drawIcon(slot.item, slotRect.center());
        }

        for (zon.slots, 0..) |offset, i| {
            const bagIndex = first + i;
            const slotRect = zhu.Rect.init(offset, zon.slotSize);
            const slot = inventory.store.get(bagIndex) orelse continue;
            if (slot.count <= 1) continue;
            if (hidden) |index| if (index == bagIndex) continue;

            item.drawCount(slot.count, slotRect);
        }

        _ = zhu.camera.useCustom(.windowAt(shift));

        menu.drawImage();

        const args = .{ inventory.activePage + 1, zon.pageCount };
        zhu.text.drawFmt("{d}/{d}", args, zon.pageText.add(menu.position), .{
            .anchor = .center,
            .color = .black,
        });
    }

    fn drawFocus(inventory: *const Inventory) void {
        if (!visible) return;
        const index = focus orelse return;
        if (index / pageSize != inventory.activePage) return;
        const stack = inventory.store.get(index) orelse return;
        item.drawTooltip(stack.item, .{ .beside = panelRect.offset(menu.position) });
    }

    fn buttonAt(pos: zhu.Vector2) bool {
        for (menu.buttons) |button| {
            if (button.shape.offset(menu.position).contains(pos)) return true;
        }
        return false;
    }

    fn hitAt(page: usize, pos: zhu.Vector2) ?drag.Hit {
        if (!visible) return null;
        if (buttonAt(pos)) return .ui;
        const local = pos.sub(menu.position);
        if (!panelRect.contains(local)) return null;

        const slotRect = zhu.Rect.init(.zero, zon.slotSize);
        for (zon.slots, 0..) |offset, i| {
            if (!slotRect.offset(offset).contains(local)) continue;
            return .{ .bag = page * pageSize + i };
        }
        return .panel;
    }
};

const bar = struct {
    const Zon = struct {
        imageId: zhu.graphics.ImageId,
        position: zhu.Vector2,
        size: zhu.Vector2,
        slotSize: zhu.Vector2,
        slots: [10]zhu.Vector2,
        panel: zhu.NineImage.Source,
        slot: zhu.NineImage.Source,
        selected: zhu.NineImage.Source,
    };

    const zon: Zon = @import("bar.zon");
    var visible: bool = true;
    var tipSlot: ?usize = null;

    fn updateKeys(inventory: *Inventory) void {
        if (zhu.action.pressed(.hotbar)) {
            visible = !visible;
            if (!visible) {
                tipSlot = null;
                drag.cancel(.bar);
            }
        }

        const keys = zhu.action.get(.hotbars);
        std.debug.assert(keys.len == inventory.hotbar.len);
        for (keys, 0..) |code, index| {
            if (!zhu.key.pressed(code)) continue;
            inventory.activeHotbar = index;
            return;
        }
    }

    fn hitAt(pos: zhu.Vector2) ?drag.Hit {
        if (!visible) return null;
        const local = pos.sub(zon.position);
        const panel = zhu.Rect.init(.zero, zon.size);
        if (!panel.contains(local)) return null;
        const slotRect = zhu.Rect.init(.zero, zon.slotSize);
        for (zon.slots, 0..) |offset, i| {
            if (slotRect.offset(offset).contains(local)) return .{ .bar = i };
        }
        return .ui;
    }

    fn draw(inventory: *Inventory, hidden: ?usize) void {
        const previous = zhu.camera.useCustom(.windowAt(zon.position));
        defer _ = zhu.camera.useCustom(previous);

        const atlas = zhu.assets.getImage(zon.imageId).?;
        const panelImage = zhu.NineImage.from(atlas, zon.panel);
        const slotImage = zhu.NineImage.from(atlas, zon.slot);
        const selectedImage = zhu.NineImage.from(atlas, zon.selected);

        // 绘制面板
        const panelRect = zhu.Rect.init(.zero, zon.size);
        zhu.batch.drawNine(panelImage, panelRect);

        for (zon.slots, 0..) |offset, i| {
            const rect = zhu.Rect.init(offset, zon.slotSize);
            // 绘制槽位
            zhu.batch.drawNine(slotImage, rect);

            if (i == inventory.activeHotbar) {
                zhu.batch.drawNine(selectedImage, rect);
            }
        }

        for (inventory.hotbar, zon.slots, 0..) |binding, offset, i| {
            const rect = zhu.Rect.init(offset, zon.slotSize);
            const index = binding orelse continue;
            const slot = inventory.store.get(index) orelse continue;
            if (hidden == i) continue;

            item.drawIcon(slot.item, rect.center());
        }

        for (inventory.hotbar, zon.slots, 0..) |binding, offset, i| {
            const rect = zhu.Rect.init(offset, zon.slotSize);
            const index = binding orelse continue;
            const slot = inventory.store.get(index) orelse continue;
            if (slot.count <= 1) continue;
            if (hidden == i) continue;

            item.drawCount(slot.count, rect);
        }
    }
};

const drag = struct {
    const Hit = union(enum) {
        bag: usize,
        bar: usize,
        panel,
        ui,

        fn bagIndex(self: Hit, inventory: *const Inventory) ?usize {
            return switch (self) {
                .bag => |index| index,
                .bar => |index| inventory.hotbar[index],
                else => null,
            };
        }
    };

    const Area = struct {
        page: usize,
        hit: ?Hit = null,

        pub fn contains(self: *Area, pos: zhu.Vector2) bool {
            const hit = hitAt(self.page, pos) orelse return false;
            if (hit == .ui) return false;
            self.hit = hit;
            return true;
        }
    };

    var move: zhu.widget.Drag = .{};
    var source: ?Hit = null;
    var item: ?struct { index: usize, kind: ItemEnum } = null;

    fn reset() void {
        move = .{};
        source = null;
        drag.item = null;
    }

    fn cancel(owner: std.meta.Tag(Hit)) void {
        const from = source orelse return;
        const movingPanel = from == .panel;
        const origin = if (movingPanel) .bag else std.meta.activeTag(from);
        if (origin != owner) return;

        if (!movingPanel and move.active()) zhu.mouse.captured = true;
        drag.reset();
    }

    fn update(inventory: *Inventory) bool {
        var area: Area = .{ .page = inventory.activePage };
        const event = move.update(&area, 3) orelse {
            drag.reset();
            return false;
        };
        if (area.hit) |hit| {
            source = hit;
            const index = hit.bagIndex(inventory);
            const value = if (index) |i| inventory.store.get(i) else null;
            drag.item = if (value) |v| .{ .index = index.?, .kind = v.item } else null;
        }
        zhu.mouse.captured = true;

        const hit = source.?;
        switch (event) {
            .held, .move => return true,
            .release => {
                const target = hitAt(inventory.activePage, move.position);
                const hasItem = currentStack(inventory) != null;
                if (std.meta.eql(target, @as(?Hit, hit))) switch (hit) {
                    .bag => |index| if (zhu.window.key.mayNotHave) {
                        bag.focus = if (hasItem) index else null;
                    },
                    .bar => |slot| {
                        inventory.activeHotbar = slot;
                        bar.tipSlot = if (hasItem) slot else null;
                        zhu.sound.play("audio/UI_button08.ogg");
                    },
                    else => {},
                };
            },
            .drop => switch (hit) {
                .panel => bag.menu.position = bag.menu.position.add(move.offset),
                .bag, .bar => {
                    bag.focus = null;
                    dropItem(inventory, hit);
                },
                .ui => unreachable,
            },
            .cancelled => {},
        }
        drag.reset();
        return true;
    }

    fn currentStack(inventory: *const Inventory) ?Inventory.Stack {
        const info = drag.item orelse return null;
        const index = source.?.bagIndex(inventory) orelse return null;
        if (index != info.index) return null;
        const value = inventory.store.get(index) orelse return null;
        return if (value.item == info.kind) value else null;
    }

    fn dropItem(inventory: *Inventory, from: Hit) void {
        _ = currentStack(inventory) orelse return;
        const index = drag.item.?.index;
        const target = hitAt(inventory.activePage, move.position) orelse .ui;
        switch (target) {
            .bag => |bagIndex| _ = inventory.move(index, bagIndex),
            .bar => |barIndex| if (from == .bar) {
                inventory.hotbarMove(from.bar, barIndex);
            } else inventory.hotbarBind(barIndex, index),
            else => if (from == .bar) {
                inventory.hotbar[from.bar] = null;
            },
        }
    }

    fn panelOffset() zhu.Vector2 {
        const from = source orelse return .zero;
        if (from != .panel or !move.started or !move.active()) return .zero;
        return move.offset;
    }

    fn draw(stack: Inventory.Stack) void {
        const pos = move.position;
        const icon = factory.itemConfig(stack.item).icon;
        const size = bag.zon.slotSize;
        zhu.batch.drawImage(factory.resolveImage(icon), pos, .{
            .size = size,
            .anchor = .center,
            .color = zhu.Color.white.withAlpha(0.6),
        });

        if (stack.count <= 1) return;
        const rect = zhu.Rect.init(pos.sub(size.scale(0.5)), size);
        @import("item.zig").drawCount(stack.count, rect);
    }
};

fn testReset() void {
    reset();
    zhu.window.resetInput();
    zhu.mouse.captured = false;
    zhu.mouse.pos = zhu.Vector2.inf.neg();
}

fn testWorld() World {
    testReset();
    zhu.window.viewRect = .init(.zero, .xy(640, 360));
    zhu.window.scale = .one;
    var world = World.init(std.testing.allocator);
    world.addResource(Inventory{});
    world.addResource(Notice{});
    return world;
}

fn testPointer(pos: zhu.Vector2, phase: enum { press, move, release, cancel }) void {
    zhu.window.endInput();
    zhu.window.frameCount +%= 1;
    zhu.mouse.pos = pos;
    zhu.mouse.captured = false;
    if (phase == .press) {
        zhu.key.set(.MOUSE_LEFT, true);
        zhu.touch.points[0] = .{ .id = 0, .start = pos, .raw = pos, .pos = pos };
        return;
    }
    const point = &zhu.touch.points[0].?;
    point.pos, point.raw = .{ pos, pos };
    if (phase == .move) return;
    zhu.key.set(.MOUSE_LEFT, false);
    point.state = if (phase == .release) .ended else .cancelled;
}

test "拖出后回到原快捷栏松手不会重新选择该槽位" {
    var world = testWorld();
    defer world.deinit();
    defer testReset();
    const inv = world.getResourcePtr(Inventory).?;
    inv.store.stacks[0] = .{ .item = .strawberry, .count = 2 };
    inv.hotbar[0] = 0;
    inv.activeHotbar = 4;

    const pos = bar.zon.position.add(bar.zon.slots[0]).add(bar.zon.slotSize.scale(0.5));
    testPointer(pos, .press);
    _ = update(&world);
    testPointer(pos.add(.xy(8, 0)), .move);
    _ = update(&world);
    testPointer(pos, .release);
    _ = update(&world);

    try std.testing.expectEqual(4, inv.activeHotbar.?);
}

test "空快捷栏可点击选择但拖动不选择目标槽位" {
    var world = testWorld();
    defer world.deinit();
    defer testReset();
    const inv = world.getResourcePtr(Inventory).?;
    const center = bar.zon.slotSize.scale(0.5);
    const pos = bar.zon.position.add(bar.zon.slots[4]).add(center);

    testPointer(pos, .press);
    _ = update(&world);
    testPointer(pos, .release);
    _ = update(&world);
    try std.testing.expectEqual(4, inv.activeHotbar.?);

    testPointer(pos, .press);
    _ = update(&world);
    const target = bar.zon.position.add(bar.zon.slots[5]).add(center);
    testPointer(target, .release);
    _ = update(&world);
    try std.testing.expectEqual(4, inv.activeHotbar.?);
}

test "隐藏快捷栏后数字键仍可选槽且鼠标可穿过原区域" {
    var world = testWorld();
    defer world.deinit();
    defer testReset();
    const inventory = world.getResourcePtr(Inventory).?;

    zhu.key.set(zhu.action.get(.hotbar)[0], true);
    zhu.key.set(zhu.action.get(.hotbars)[4], true);
    _ = update(&world);
    try std.testing.expectEqual(4, inventory.activeHotbar.?);

    const pos = bar.zon.position.add(bar.zon.slots[0]).add(.xy(16, 16));
    testPointer(pos, .press);
    _ = update(&world);
    try std.testing.expect(!zhu.mouse.captured);
    testPointer(pos, .release);
    _ = update(&world);
    try std.testing.expectEqual(4, inventory.activeHotbar.?);
}

test "取消拖出快捷栏的物品不会解除绑定" {
    var world = testWorld();
    defer world.deinit();
    defer testReset();
    const inv = world.getResourcePtr(Inventory).?;
    inv.store.stacks[0] = .{ .item = .strawberry, .count = 2 };
    inv.hotbar[0] = 0;

    const pos = bar.zon.position.add(bar.zon.slots[0]).add(bar.zon.slotSize.scale(0.5));
    testPointer(pos, .press);
    _ = update(&world);
    testPointer(.xy(10, 10), .move);
    _ = update(&world);
    testPointer(.xy(10, 10), .cancel);
    _ = update(&world);

    try std.testing.expectEqual(0, inv.hotbar[0].?);
}

test "背包空槽和按钮优先于面板及被遮挡的快捷栏" {
    var world = testWorld();
    defer world.deinit();
    defer testReset();
    const inv = world.getResourcePtr(Inventory).?;
    inv.activeHotbar = 4;
    inv.store.stacks[1] = .{ .item = .strawberry, .count = 2 };
    inv.hotbar[0] = 1;
    bag.visible = true;
    const offset = bar.zon.slots[0].sub(bag.zon.slots[0]);
    const origin = bar.zon.position.add(offset);
    const corner = bag.zon.menu.position.add(.xy(5, 5));
    testPointer(corner, .press);
    _ = update(&world);
    testPointer(corner.add(origin.sub(bag.zon.menu.position)), .release);
    _ = update(&world);

    const center = bag.zon.slots[0].add(bag.zon.slotSize.scale(0.5));
    const pos = origin.add(center);
    try std.testing.expectEqual(0, hitAt(0, pos).?.bag);

    testPointer(pos, .press);
    _ = update(&world);
    const target = bar.zon.position.add(bar.zon.slots[9]).add(.xy(16, 16));
    testPointer(target, .release);
    _ = update(&world);
    try std.testing.expectEqual(0, hitAt(0, pos).?.bag);
    try std.testing.expectEqual(@as(?usize, 1), inv.hotbar[0]);
    try std.testing.expectEqual(null, inv.hotbar[9]);

    const nextButton = bag.zon.menu.buttons[1].shape.toRect();
    const next = origin.add(nextButton.center());
    testPointer(next, .press);
    _ = update(&world);
    testPointer(next.add(.xy(1, 0)), .release);
    _ = update(&world);
    try std.testing.expectEqual(1, inv.activePage);
    const edge = origin.add(nextButton.min).add(.xy(0.5, 0.5));
    try std.testing.expect(bag.buttonAt(edge));
}

test "按住上页按钮后移到下页按钮松手不会翻页" {
    var world = testWorld();
    defer world.deinit();
    defer testReset();
    const inventory = world.getResourcePtr(Inventory).?;
    bag.visible = true;

    const menu = bag.zon.menu;
    const prev = menu.position.add(menu.buttons[0].shape.center());
    const next = menu.position.add(menu.buttons[1].shape.center());
    testPointer(prev, .press);
    _ = update(&world);
    testPointer(next, .release);
    _ = update(&world);

    try std.testing.expectEqual(0, inventory.activePage);
}

test "拖动中的种子耗尽后松手保留目标快捷栏绑定" {
    var world = testWorld();
    defer world.deinit();
    defer testReset();
    const inventory = world.getResourcePtr(Inventory).?;
    bag.visible = true;
    inventory.store.stacks[0] = .{ .item = .strawberry_seed, .count = 1 };
    inventory.store.stacks[1] = .{ .item = .hoe, .count = 1 };
    inventory.hotbar[0] = 1;

    const from = bag.zon.menu.position.add(bag.zon.slots[0]).add(.xy(16, 16));
    const to = bar.zon.position.add(bar.zon.slots[0]).add(.xy(16, 16));
    testPointer(from, .press);
    _ = update(&world);
    try std.testing.expect(inventory.use(.strawberry_seed, 1));
    testPointer(to, .release);
    _ = update(&world);

    try std.testing.expectEqual(@as(?usize, 1), inventory.hotbar[0]);
}

test "快捷键关闭背包时松手不会绑定正在拖动的物品" {
    var world = testWorld();
    defer world.deinit();
    defer testReset();
    const inventory = world.getResourcePtr(Inventory).?;
    bag.visible = true;
    inventory.store.stacks[0] = .{ .item = .strawberry, .count = 1 };

    const from = bag.zon.menu.position.add(bag.zon.slots[0]).add(.xy(16, 16));
    const to = bar.zon.position.add(bar.zon.slots[0]).add(.xy(16, 16));
    testPointer(from, .press);
    _ = update(&world);
    testPointer(to, .release);
    zhu.key.set(zhu.action.get(.inventory)[0], true);
    _ = update(&world);

    try std.testing.expectEqual(null, inventory.hotbar[0]);
}

test "关闭再打开背包后原触点不会继续拖动面板" {
    var world = testWorld();
    defer world.deinit();
    defer testReset();
    bag.visible = true;

    const origin = bag.zon.menu.position;
    const corner = origin.add(.xy(5, 5));
    const key = zhu.action.get(.inventory)[0];
    testPointer(corner, .press);
    _ = update(&world);

    testPointer(corner, .move);
    zhu.key.set(key, true);
    _ = update(&world);
    try std.testing.expect(!bag.visible);

    testPointer(corner.add(.xy(40, 0)), .release);
    zhu.key.set(key, false);
    zhu.key.set(key, true);
    _ = update(&world);

    try std.testing.expect(bag.visible);
    try std.testing.expectEqual(origin, bag.menu.position);
}
