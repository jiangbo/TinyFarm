const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const factory = @import("../factory.zig");
const item = @import("item.zig");
const Inventory = @import("../resource/Inventory.zig");
const Notice = @import("../resource/Notice.zig");

const ItemEnum = @import("../component.zig").item.ItemEnum;
const World = ecs.World;
const dpad = [_]zhu.key.Code{ .PAD_LEFT, .PAD_RIGHT, .PAD_UP, .PAD_DOWN };
const Update = union(enum) {
    closed,
    open: struct { canUse: bool, barVisible: bool },
};

var updatedFrame: u64 = 0;

pub fn init() void {
    if (zhu.window.key.mayNotHave) {
        bag.menu.position = zhu.camera.place(bag.zon.size, .center);
    }
    reset();
}

pub fn reset() void {
    updatedFrame = 0;
    bag.menu.reset();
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
    zhu.key.block(&dpad);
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

    // 1. 先处理背包开关和翻页，再处理快捷栏按键。
    const wasOpen = bag.visible;
    const bagHandled = bag.update(inventory);
    const use = (wasOpen or bag.visible) and zhu.action.takePressed(.use_item);
    bar.updateKeys(inventory);
    if (bagHandled) return;

    // 2. 更新槽位手势或面板移动。
    if (drag.update(inventory)) return;

    if (use) {
        if (bag.useSlot(inventory)) |index| {
            useItem(inventory, world.getResourcePtr(Notice).?, index);
            return;
        }
    }

    // 3. 处理悬停和右键。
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

    if (zhu.window.lastDevice == .mouse) {
        if (hitAt(inventory.activePage, zhu.mouse.pos)) |hover| {
            if (drawTooltip(inventory, hover)) return;
        }
    }
    if (bar.tipSlot) |slot| {
        if (drawTooltip(inventory, .{ .bar = slot })) return;
    }
    bag.drawFocus(inventory);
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
        imageId: zhu.assets.Id,
        size: zhu.Vector2,
        pageCount: usize,
        columns: usize,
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
        if (visible and zhu.key.takePressed(.PAD_EAST)) {
            close();
            return true;
        }
        if (zhu.action.pressed(.inventory)) {
            if (visible) close() else visible = true;
        }

        const canUseButtons = visible and !drag.move.active();
        if (!canUseButtons) return false;

        const page = inventory.activePage;
        const clicked = menu.updateEnum(Button, .{ .nav = .none });
        if (clicked) |button| switch (button) {
            .prev => turnPage(inventory, false),
            .next => turnPage(inventory, true),
            .close => close(),
        };
        if (clicked != null or menu.pressed != null) {
            if (inventory.activePage != page) focus = null;
            zhu.mouse.captured = true;
            return true;
        }

        const prev = zhu.action.pressed(.hotbar_prev);
        const next = zhu.action.pressed(.hotbar_next);
        if (prev != next) {
            turnPage(inventory, next);
            const slot = (focus orelse 0) % pageSize;
            focus = inventory.activePage * pageSize + slot;
        }
        moveFocus(inventory.activePage);
        return false;
    }

    fn turnPage(inventory: *Inventory, next: bool) void {
        const page = &inventory.activePage;
        page.* = if (next) @min(page.* + 1, zon.pageCount - 1) else page.* -| 1;
    }

    fn moveFocus(page: usize) void {
        const left, const right, const up, const down = dpad;
        const dx = buttonStep(left, right);
        const dy = buttonStep(up, down);
        if (dx == 0 and dy == 0) return;

        const first = page * pageSize;
        const index = focus orelse {
            focus = first;
            return;
        };
        const slot = index % pageSize;
        const cols = zon.columns;
        const column: i32 = @intCast(slot % cols);
        const row: i32 = @intCast(slot / cols);
        const x: usize = @intCast(std.math.clamp(column + dx, 0, cols - 1));
        const y: usize = @intCast(std.math.clamp(row + dy, 0, pageSize / cols - 1));
        focus = first + y * cols + x;
    }

    fn buttonStep(before: zhu.key.Code, after: zhu.key.Code) i32 {
        const back: i32 = @intFromBool(zhu.key.pressed(before));
        return @as(i32, @intFromBool(zhu.key.pressed(after))) - back;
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
        const previous = zhu.batch.swapCamera(.windowAt(origin));
        defer _ = zhu.batch.swapCamera(previous);

        const atlas = zhu.getImageById(zon.imageId).?;
        const panelImage = zhu.NineImage.from(atlas, zon.panel);
        const slotImage = zhu.NineImage.from(atlas, zon.slot);

        zhu.batch.drawNine(panelImage, panelRect, .{});

        const first = inventory.activePage * pageSize;
        for (zon.slots, 0..) |offset, i| {
            const rect = zhu.Rect.init(offset, zon.slotSize);
            zhu.batch.drawNine(slotImage, rect, .{});
            if (focus == first + i) {
                const sheet = zhu.getImageById(bar.zon.imageId).?;
                const frame = zhu.NineImage.from(sheet, bar.zon.selected);
                zhu.batch.drawNine(frame, rect, .{});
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

        _ = zhu.batch.swapCamera(.windowAt(shift));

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
        imageId: zhu.assets.Id,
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

        if (bag.visible) return;
        const prev = zhu.action.pressed(.hotbar_prev);
        const next = zhu.action.pressed(.hotbar_next);
        if (prev == next) return;

        const count = inventory.hotbar.len;
        if (inventory.activeHotbar) |slot| {
            const step = if (prev) count - 1 else 1;
            inventory.activeHotbar = (slot + step) % count;
        } else {
            inventory.activeHotbar = if (prev) count - 1 else 0;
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
        const previous = zhu.batch.swapCamera(.windowAt(zon.position));
        defer _ = zhu.batch.swapCamera(previous);

        const atlas = zhu.getImageById(zon.imageId).?;
        const panelImage = zhu.NineImage.from(atlas, zon.panel);
        const slotImage = zhu.NineImage.from(atlas, zon.slot);
        const selectedImage = zhu.NineImage.from(atlas, zon.selected);

        // 绘制面板
        const panelRect = zhu.Rect.init(.zero, zon.size);
        zhu.batch.drawNine(panelImage, panelRect, .{});

        for (zon.slots, 0..) |offset, i| {
            const rect = zhu.Rect.init(offset, zon.slotSize);
            // 绘制槽位
            zhu.batch.drawNine(slotImage, rect, .{});

            if (i == inventory.activeHotbar) {
                zhu.batch.drawNine(selectedImage, rect, .{});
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
                    .bag => |index| {
                        const touch = zhu.window.key.mayNotHave;
                        bag.focus = if (touch and hasItem) index else null;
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
