const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const config = @import("../config.zig");
const Bag = @import("Bag.zig");
const resource = @import("../resource.zig");

const widget = zhu.extend.widget;
const spatial = zhu.extend.spatial;
const Rect = zhu.Rect;
const Inventory = resource.Inventory;
const Part = config.Equipment.Part;
const gold = zhu.Color.rgba(224, 175, 104, 255);

pub const Tab = enum { bag, equipment, quest, map, options };

const layout: struct {
    menu: widget.Menu,
    tabTooltip: widget.Tooltip,
    tabUnderline: struct { height: f32, color: zhu.Color },
    pageOrigin: zhu.Vector2,
    toolbar: Rect,
    toolbarDivider: widget.Panel,
    bag: struct {
        sort: widget.ClickButton,
        trash: widget.ClickButton,
        footer: Rect,
        footerDivider: widget.Panel,
        message: widget.Label,
        gold: widget.Label,
        capacity: widget.Label,
        name: widget.Label,
        category: widget.Label,
        description: widget.Label,
        discard: widget.Menu,
        slots: zhu.extend.slot.Panel,
        bar: zhu.extend.slot.Panel,
        hud: zhu.extend.slot.Panel,
    },
    equipment: struct {
        name: widget.Label,
        summary: widget.Label,
        divider: widget.Panel,
        partButtons: [std.enums.values(Part).len]widget.Button,
        partPaint: widget.Paint,
        iconSize: f32,
        hintSize: f32,
        hints: zhu.enums.FieldStruct(Part, zhu.Image.Name),
        unequip: widget.ClickButton,
        scroll: widget.Scroll,
        rowHeight: f32,
        rowGap: f32,
        rowBorder: zhu.Color,
        rowIcon: Rect,
        item: widget.Label,
        delta: widget.Label,
        empty: widget.Label,
        selected: zhu.Color,
    },
    party: struct {
        card: widget.Panel,
        gap: f32,
        emptyAlpha: u8,
        portrait: Rect,
        name: widget.Label,
        progress: widget.Label,
        hp: widget.Label,
        mp: widget.Label,
    },
} = @import("inventory.zon");

const journal: struct {
    quest: struct {
        title: widget.Label,
        empty: widget.Label,
        status: widget.Label,
        card: widget.TextPanel,
        description: zhu.text.Option,
        progress: zhu.text.Option,
        titleHeight: f32,
        cardGap: f32,
        emptyHeight: f32,
        divider: widget.Panel,
        sectionGap: f32,
        completedHeight: f32,
        completedColor: zhu.Color,
    },
    map: struct {
        frame: Rect,
        background: zhu.Color,
        border: zhu.Color,
        markerSize: f32,
        outlinePadding: f32,
        highlightAlpha: f32,
        readyBorderAlpha: f32,
        focusColor: zhu.Color,
        markers: zhu.enums.FieldStruct(mapPage.Kind, mapPage.MarkerStyle),
        detail: zhu.Vector2,
        title: widget.Label,
        category: widget.Label,
        description: widget.Label,
    },
    options: struct {
        buttons: widget.ButtonGroup,
        label: widget.Label,
        speed: widget.Label,
        selectedBorder: zhu.Color,
        on: optionsPage.Toggle,
        off: optionsPage.Toggle,
    },
} = @import("journal.zon");

const toolbar = layout.toolbar;

pub const defaultHotbar = Bag.initBar(layout.bag.hud);

pub fn open(world: *ecs.World, tab: Tab) void {
    if (tab == .map) mapPage.open(world);
    if (tab == .options) optionsPage.buttons.reset();
    panel.active = tab;
    panel.menu = layout.menu;
    bagPage.reset();
}

/// 只消费页签快捷键，不处理面板指针输入。
pub fn takeShortcut() ?Tab {
    const index = layout.menu.buttons.takeShortcut() orelse return null;
    return panel.tabs[index];
}

/// 返回本帧是否请求关闭菜单。
pub fn update(world: *ecs.World, delta: f32) bool {
    defer zhu.touch.block();
    if (bagPage.discard.pending != null) {
        bagPage.discard.update(world.getResource(Inventory));
        return false;
    }
    if (zhu.action.takePressed(.cancel)) return true;
    if (panel.active == .bag and bagPage.busy()) {
        if (zhu.action.takePressed(.inventory)) return true;
        bagPage.updateBusy(world);
        return false;
    }

    if (panel.update()) |event| {
        if (event == panel.closeEvent) return true;
        const target = panel.tabs[event];
        if (target != panel.active) open(world, target);
        return false;
    }
    switch (panel.active) {
        .bag => bagPage.update(world),
        .map => mapPage.update(world, delta),
        .options => optionsPage.update(world),
        .quest, .equipment => {},
    }
    return false;
}

pub fn draw(world: *const ecs.World) void {
    panel.draw();
    party.draw(world);
    switch (panel.active) {
        .bag => bagPage.draw(world),
        .quest => questPage.draw(world),
        .map => mapPage.draw(world),
        .options => optionsPage.draw(world),
        .equipment => {},
    }
    panel.drawTabHint();
}

const panel = struct {
    // ZON 的事件编号和按钮顺序与 Tab 一致，最后一个按钮关闭面板。
    const tabs = std.enums.values(Tab);
    const closeEvent = tabs.len;
    var active: Tab = .bag;
    var menu: widget.Menu = layout.menu;

    fn update() ?u16 {
        if (takeShortcut()) |tab| {
            return if (tab == active) closeEvent else @backingInt(tab);
        }

        if (menu.update(.{ .nav = .none, .selectOnHover = false })) |event| {
            return event;
        }
        const prev = zhu.action.pressed(.hotbar_prev);
        const next = zhu.action.pressed(.hotbar_next);
        if (prev == next) return null;
        const step: usize = if (next) 1 else tabs.len - 1;
        const index: usize = @backingInt(active);
        return @intCast((index + step) % tabs.len);
    }

    fn draw() void {
        menu.drawImage();
        layout.toolbarDivider.draw(toolbar.min);

        const rect = menu.buttons.items[@backingInt(active)].shape.rect;
        const underline = layout.tabUnderline;
        const line = rect.place(.xy(rect.size.x, underline.height), .xy(0, 1));
        zhu.batch.drawShape(line, .{ .color = underline.color });
    }

    fn drawTabHint() void {
        const index = menu.buttons.hovered() orelse return;
        const button = menu.buttons.items[index];
        const shortcut = button.shortcut orelse return;
        const name = button.hint.toText();
        const keys = zhu.action.get(shortcut.action);
        var buffer: [128]u8 = undefined;
        var label = name;
        if (keys.len > 0) {
            label = zhu.format(&buffer, "{s} {s}", .{ name, @tagName(keys[0]) });
        }

        layout.tabTooltip.draw(label, zhu.mouse.pos);
    }
};

const bagPage = struct {
    const ItemId = config.Item.Id;
    const style = layout.bag;
    const footer = style.footer;
    const trashRect = style.trash.shape.rect;
    const defaultBag = Bag.init(style.slots, style.bar, trashRect);

    var sort = style.sort;
    var trash = style.trash;
    var bag = defaultBag;

    fn busy() bool {
        return bag.view.busy();
    }

    fn reset() void {
        discard.pending = null;
        sort = style.sort;
        trash = style.trash;
        bag = defaultBag;
    }

    fn updateBusy(world: *ecs.World) void {
        if (bag.updateBusy(world)) |index| {
            discard.open(world.getResource(Inventory), index);
        }
    }

    fn update(world: *ecs.World) void {
        std.debug.assert(!busy());
        const inv = world.getResource(Inventory);
        // 已按住的按钮优先处理松手，另一按钮不接收第二个触点。
        if (trash.click.press == null and sort.update(.zero)) {
            inv.sort();
            bag.view.focus = null;
            return;
        }
        if (!sort.click.pressed() and trash.update(.zero)) {
            const slot = bag.view.focus orelse return;
            if (slot == .bag) discard.open(inv, slot.bag);
            return;
        }
        const request = bag.update(world, widget.Nav.read(.press)) orelse return;
        if (request == .discard) discard.open(inv, request.discard);
    }

    fn draw(world: *const ecs.World) void {
        const inv = world.getResource(Inventory);
        const pos = bag.view.draggingPos(&inv.bag);
        drawButton(&sort, false);
        drawButton(&trash, pos != null and trashRect.contains(pos.?));
        drawFooter(inv);
        const message = world.getResource(resource.Notice).item();
        if (message.timer > 0) {
            style.message.drawText(message.text(), toolbar.min.addX(toolbar.size.x));
        }
        bag.draw(world);
        if (discard.pending) |pending| discard.draw(pending);
    }

    fn drawButton(button: *const widget.ClickButton, dragOver: bool) void {
        if (!dragOver and zhu.input.lastDevice == .mouse) return button.draw(.zero);

        // 触屏按下和拖拽经过只换图，不使用鼠标悬停的高亮。
        var icon = button.style.normal;
        if (dragOver or button.click.pressed()) {
            icon.paint.image = button.style.get(.pressed).paint.image;
        }
        icon.drawImage(button.shape);
    }

    fn drawFooter(inv: *const Inventory) void {
        style.footerDivider.draw(footer.min);
        const right = footer.min.addX(footer.size.x);
        const amount = .{ .amount = inv.gold };
        style.gold.drawI18nNamed(.@"inventory.party.gold_label", amount, right);
        const args = .{ .used = inv.bag.usedSlots(), .total = Inventory.capacity };
        style.capacity.drawI18nNamed(.@"inventory.capacity_label", args, right);

        const slot = bag.view.focus orelse return;
        if (inv.bag.slotItem(slot)) |kind| drawDetail(kind);
    }

    fn drawDetail(kind: ItemId) void {
        const data = config.Item.get(kind);
        const name = zhu.i18n.get(data.name);
        const width = zhu.text.measure(name, style.name.option).x;
        style.name.drawText(name, footer.min);
        const nameEnd = footer.min.add(style.name.position).addX(width);
        style.category.drawI18n(data.category, nameEnd);
        style.description.drawI18n(data.description, footer.min);
    }

    const discard = struct {
        const Discard = struct {
            index: usize,
            stack: Inventory.Stack,
        };

        var pending: ?Discard = null;
        var dialog: widget.Menu = style.discard;

        fn open(inv: *const Inventory, index: usize) void {
            const stack = inv.bag.get(index) orelse return;
            pending = .{ .index = index, .stack = stack };
            dialog.overlay = layout.menu.overlay;
            dialog.panel.paint = layout.menu.panel.paint;
            dialog.title.option.scale = zhu.text.sizeToScale(16);
            dialog.centerInWindow();
            dialog.reset();
            dialog.buttons.selected = 1; // 默认选中取消。
        }

        fn update(inv: *Inventory) void {
            if (zhu.action.takePressed(.inventory)) {
                pending = null;
                return;
            }
            const event = dialog.update(.{}) orelse return;
            const request = pending.?;
            pending = null;
            if (event != 0) return;

            const current = inv.bag.get(request.index) orelse return;
            if (!std.meta.eql(current, request.stack)) return;
            inv.bag.clearAt(request.index);
            bag.view.focus = null;
        }

        fn draw(request: Discard) void {
            dialog.drawImage();
            const stack = request.stack;
            const name = zhu.i18n.get(config.Item.get(stack.item).name);
            const args = .{ .item = name, .count = stack.count };
            const title = zhu.i18n.Name.@"inventory.action.discard_item_count";
            dialog.title.drawI18nNamed(title, args, dialog.position);

            const group = &dialog.buttons;
            for (group.items, 0..) |button, index| {
                const rect = button.shape.rect.offset(dialog.position);
                const color = if (group.selected == index) gold else zhu.Color.white;
                zhu.batch.drawRectBorder(rect, .{ .color = color });
                zhu.text.draw(button.label.toText(), rect.center(), .{
                    .anchor = .center,
                    .color = color,
                    .scale = zhu.text.sizeToScale(14),
                });
            }
        }
    };
};

const questPage = struct {
    const Quest = config.Quest;
    const Entry = resource.Quest.Entry;
    const style = journal.quest;

    fn draw(world: *const ecs.World) void {
        const quests = world.getResource(resource.Quest);
        const ids = std.enums.values(Quest.Id);
        var pos = layout.pageOrigin;

        style.title.drawI18n(.@"inventory.quest.active_title", pos);
        pos.y += style.titleHeight;
        const activeStart = pos.y;
        for (ids) |id| {
            const entry = quests.get(id);
            if (entry.status != .active and entry.status != .ready) continue;
            drawActiveCard(pos, Quest.get(id), entry);
            pos.y += style.card.size.y + style.cardGap;
        }
        if (pos.y == activeStart) {
            style.empty.drawI18n(.@"inventory.quest.active_empty", pos);
            pos.y += style.emptyHeight;
        }

        style.divider.draw(pos);
        pos.y += style.sectionGap;

        style.title.drawI18n(.@"inventory.quest.completed_title", pos);
        pos.y += style.titleHeight;
        var card = style.card;
        card.size.y = style.completedHeight;
        var status = style.status;
        status.option.color = style.completedColor;

        const completedStart = pos.y;
        for (ids) |id| {
            if (quests.status(id) != .completed) continue;
            const title = zhu.i18n.get(Quest.get(id).title);
            card.draw(title, pos);
            const right = pos.add(card.position).addX(card.size.x);
            status.drawI18n(.@"inventory.quest.status.completed", right);
            pos.y += card.size.y + style.cardGap;
        }
        if (pos.y == completedStart) {
            style.empty.drawI18n(.@"inventory.quest.completed_empty", pos);
        }
    }

    fn drawActiveCard(pos: zhu.Vector2, data: Quest, entry: Entry) void {
        const card = style.card;
        const title = zhu.i18n.get(data.title);
        const description = zhu.i18n.get(data.description);

        var buffer: [1024]u8 = undefined;
        const progress = progressText(&buffer, data, entry);

        card.drawLines(&.{
            .{ .text = title, .option = card.option },
            .{ .text = description, .option = style.description },
            .{ .text = progress, .option = style.progress },
        }, pos);

        const status: zhu.i18n.Name = switch (entry.status) {
            .active => .@"inventory.quest.status.in_progress",
            .ready => .@"inventory.quest.status.ready",
            .available, .completed => unreachable,
        };
        const right = pos.add(card.position).addX(card.size.x);
        style.status.drawI18n(status, right);
    }

    fn progressText(buffer: []u8, data: Quest, entry: Entry) []const u8 {
        const target = data.objective.defeat;
        const enemy = config.Enemy.get(target.enemy);
        const key = .@"inventory.quest.progress.defeat_enemy_count";
        return zhu.i18n.format(buffer, key, .{
            .enemy = zhu.i18n.get(enemy.name),
            .current = entry.progress,
            .count = target.count,
        });
    }
};

const party = struct {
    const style = layout.party;

    fn draw(world: *const ecs.World) void {
        const avatar = world.getResource(resource.Avatar);
        const roster = world.getResource(resource.Party);
        const active = roster.activeMembers();
        var card = style.card;
        for (0..resource.Party.maxSlots) |i| {
            if (i < active.len) {
                card.draw(.zero);
                drawMember(card.position, avatar, roster, active[i]);
            } else {
                card.paint.color.a = style.emptyAlpha;
                card.draw(.zero);
                var name = style.name;
                name.option.color.a = style.emptyAlpha;
                name.drawText("---", card.position);
            }
            card.position.y += card.size.y + style.gap;
        }
    }

    fn drawMember(
        pos: zhu.Vector2,
        avatar: *const resource.Avatar,
        roster: *const resource.Party,
        id: resource.Party.ActorId,
    ) void {
        const actor = config.Actor.get(id);
        const portrait = style.portrait.offset(pos);
        if (actor.portrait) |image| {
            zhu.batch.drawImage(zhu.image(image), portrait.min, .{
                .size = portrait.size,
            });
        } else avatar.drawPortrait(portrait.min, portrait.size.x);

        if (id == .player) {
            style.name.drawText(std.mem.sliceTo(&avatar.name, 0), pos);
        } else style.name.drawI18n(actor.name, pos);

        const state = roster.member(id);
        const stats = roster.stats.get(id);
        const progress = stats.progress;
        const expToNext = progress.nextLevelExp - state.totalExp;
        var levelBuffer: [32]u8 = undefined;
        var expBuffer: [32]u8 = undefined;
        const level = zhu.i18n.format(&levelBuffer, .@"inventory.party.level", .{
            .level = progress.level,
        });
        var exp: []const u8 = undefined;
        if (expToNext == 0) {
            exp = zhu.i18n.get(.@"inventory.party.exp_max");
        } else {
            exp = zhu.i18n.format(&expBuffer, .@"inventory.party.exp_next", .{
                .amount = expToNext,
            });
        }
        style.progress.drawFmt("{s} {s}", .{ level, exp }, pos);
        style.hp.drawI18nNamed(.@"inventory.party.hp", .{
            .current = state.hp,
            .max = stats.params.mhp,
        }, pos);
        style.mp.drawI18nNamed(.@"inventory.party.mp", .{
            .current = state.mp,
            .max = stats.params.mmp,
        }, pos);
    }
};

const mapPage = struct {
    const Vector = zhu.Vector2;
    const style = journal.map;
    const frame = style.frame;
    const MarkerStyle = struct { image: zhu.Image.Name, color: zhu.Color };
    const markerStyles = zhu.enums.array.fromFields(Kind, MarkerStyle, style.markers);

    const Marker = component.map.Marker;
    const Kind = Marker.Kind;
    const MarkerView = struct {
        kind: Kind,
        rect: Rect,
        highlight: f32 = 0,
        title: []const u8,
        category: zhu.i18n.Name,
        description: Marker.Description,

        fn drawIcon(self: MarkerView, active: bool) void {
            const iconStyle = markerStyles.get(self.kind);
            const icon = zhu.image(iconStyle.image);
            const color = iconStyle.color;
            const intensity = zhu.ease.cubeOut(self.highlight);
            zhu.batch.drawImage(icon, self.rect.min, .{
                .size = self.rect.size,
                .color = color,
                .addColor = color.withAlpha(style.highlightAlpha * intensity),
            });
            const outline = self.rect.pad(.all(style.outlinePadding));
            if (active) {
                zhu.batch.drawRectBorder(outline, .{ .color = style.focusColor });
            } else if (self.kind == .ready) {
                const border = color.withAlpha(style.readyBorderAlpha);
                zhu.batch.drawRectBorder(outline, .{ .color = border });
            }
        }
    };

    var selected: usize = 0;
    var preview: Rect = undefined;
    var scale: f32 = undefined;

    fn open(world: *ecs.World) void {
        const map = world.getResource(resource.Map);
        const size = map.grid.size();
        const ratio = frame.size.div(size);
        scale = @min(ratio.x, ratio.y);
        preview = frame.place(size.scale(scale), .all(0.5));

        world.clear(MarkerView);
        const quests = world.getResource(resource.Quest);
        const avatar = world.getResource(resource.Avatar);
        const playerName = std.mem.sliceTo(&avatar.name, 0);
        var query = world.query(.{Marker});
        while (query.next()) |row| {
            const marker = row.get(Marker);
            const position = marker.position orelse
                world.get(row.entity, component.Position);
            var view = MarkerView{
                .kind = marker.kind,
                .rect = markerRect(position),
                .title = if (marker.title) |key| zhu.i18n.get(key) else playerName,
                .category = marker.category,
                .description = marker.description,
            };
            switch (marker.kind) {
                .objective => {
                    const id = marker.description.progress;
                    if (quests.status(id) != .active) continue;
                },
                .offer => {
                    const id = world.get(row.entity, component.actor.Quest);
                    switch (quests.status(id)) {
                        .available => {},
                        .ready => {
                            view.kind = .ready;
                            view.category = .@"map.quest.ready_to_turn_in";
                            view.description = .{
                                .text = .@"map.quest.return_to_giver",
                            };
                        },
                        .active, .completed => continue,
                    }
                },
                else => {},
            }
            row.add(world, view);
        }
        world.sort(MarkerView, {}, struct {
            fn before(_: void, a: MarkerView, b: MarkerView) bool {
                return @backingInt(a.kind) < @backingInt(b.kind);
            }
        }.before);
        _, const views = world.slice(MarkerView);
        selected = @intFromBool(views.len > 1);
        views[selected].highlight = 1;
    }

    fn markerRect(position: Vector) Rect {
        const size = Vector.all(style.markerSize);
        const point = preview.min.add(position.scale(scale));
        const pos = point.sub(size.mul(.xy(0.5, 1)));
        return .init(pos.clamp(frame.min, frame.max().sub(size)).round(), size);
    }

    fn pointed(rect: Rect) bool {
        if (zhu.touch.query(rect).pressed) return true;
        if (!zhu.window.isCursorShown() or !rect.contains(zhu.mouse.pos)) return false;
        zhu.mouse.style(.pointer);
        return zhu.mouse.moved;
    }

    fn update(world: *ecs.World, delta: f32) void {
        world.getResource(resource.Map).advanceAnimations(delta);
        _, const views = world.slice(MarkerView);
        defer {
            const step = delta / 0.08;
            for (views, 0..) |*marker, index| {
                const change = if (index == selected) step else -step;
                marker.highlight = std.math.clamp(marker.highlight + change, 0, 1);
            }
        }
        // 选中的图标最后绘制，重叠时优先命中。
        if (pointed(views[selected].rect)) return;
        for (views, 0..) |marker, index| {
            if (index != selected and pointed(marker.rect)) {
                selected = index;
                return;
            }
        }
        const dirs = .{ .left, .right, .up, .down };
        const direction: zhu.Direction = inline for (dirs) |dir| {
            if (zhu.action.pressed(dir)) break dir;
        } else return;
        var search = spatial.DirectionalSearch.init(views[selected].rect, direction);
        for (views, 0..) |marker, index| {
            if (search.consider(marker.rect)) selected = index;
        }
    }

    fn draw(world: *const ecs.World) void {
        const map = world.getResource(resource.Map);
        style.title.drawI18n(map.id.name(), layout.pageOrigin);
        zhu.batch.drawShape(frame, .{ .color = style.background });
        {
            const old = zhu.batch.useScissor(preview);
            defer _ = zhu.batch.useScissor(old);
            if (map.props.backgroundColor) |color| {
                zhu.batch.drawShape(preview, .{ .color = color });
            }
            map.drawPreview(preview.min, scale);
        }
        zhu.batch.drawRectBorder(frame, .{ .color = style.border });
        _, const views = world.slice(MarkerView);
        const active = &views[selected];
        var iter = std.mem.reverseIterator(views);
        while (iter.nextPtr()) |view| {
            if (view != active) view.drawIcon(false);
        }
        active.drawIcon(true);
        const pos = style.detail;
        style.title.drawText(active.title, pos);
        style.category.drawI18n(active.category, pos.addX(frame.size.x));
        switch (active.description) {
            .mapName => style.description.drawI18n(map.id.name(), pos),
            .text => |key| style.description.drawI18n(key, pos),
            .progress => |id| {
                const entry = world.getResource(resource.Quest).get(id);
                const quest = config.Quest.get(id);
                var buffer: [1024]u8 = undefined;
                const text = questPage.progressText(&buffer, quest, entry);
                style.description.drawText(text, pos);
            },
        }
    }
};

const optionsPage = struct {
    const Toggle = struct {
        background: zhu.Color,
        hover: zhu.Color,
        border: zhu.Color,
    };
    const style = journal.options;
    var buttons = style.buttons;

    fn update(world: *ecs.World) void {
        // 最后一行的两个箭头左右切换，向上都回到光标记忆。
        var nav = widget.Nav.read(.press);
        const selected = buttons.selected.?;
        nav.left = nav.left and selected == 4;
        nav.right = nav.right and selected == 3;
        nav.down = nav.down and selected < 3;
        if (nav.up and selected == 4) buttons.selected = 3;
        const event = buttons.update(layout.pageOrigin, .{
            .nav = nav,
            .selectOnHover = true,
        }) orelse return;

        const settings = world.getResource(resource.Settings);
        var battle = settings.battle;
        switch (event) {
            0 => battle.showDamagePopup = !battle.showDamagePopup,
            1 => battle.showEnemyHpBar = !battle.showEnemyHpBar,
            2 => battle.cursorMemory = !battle.cursorMemory,
            3 => battle.speedIndex -%= 1,
            4 => battle.speedIndex +%= 1,
            else => unreachable,
        }
        settings.setBattle(battle);
    }

    fn draw(world: *const ecs.World) void {
        const battle = world.getResource(resource.Settings).battle;
        buttons.showSelected = switch (zhu.input.lastDevice) {
            .keyboard, .gamepad => true,
            .mouse, .touch => false,
        };
        drawToggle(0, .@"options.damage_popups", battle.showDamagePopup);
        drawToggle(1, .@"options.enemy_hp_bar", battle.showEnemyHpBar);
        drawToggle(2, .@"options.cursor_memory", battle.cursorMemory);

        buttons.drawImage(layout.pageOrigin);
        const left = buttons.items[3].shape.center();
        const right = buttons.items[4].shape.center();
        const center = layout.pageOrigin.add(left.add(right).scale(0.5));
        const labelPos = layout.pageOrigin.addY(left.y);
        style.label.drawI18n(.@"options.battle_speed", labelPos);
        style.speed.drawFmt("x{d:.1}", .{battle.animationSpeed()}, center);
    }

    fn drawToggle(index: usize, label: zhu.i18n.Name, enabled: bool) void {
        const button = buttons.items[index];
        const state = buttons.buttonState(index);
        const visual = buttons.buttonStyle(index).get(state);
        const colors = if (enabled) style.on else style.off;
        const background = if (state == .hover) colors.hover else colors.background;
        const border = if (state == .selected) style.selectedBorder else colors.border;
        const rect = button.shape.rect.offset(layout.pageOrigin.add(visual.offset));
        const labelPos = layout.pageOrigin.addY(button.shape.center().y);
        style.label.drawI18n(label, labelPos);
        zhu.batch.drawShape(rect, .{ .color = background });
        zhu.batch.drawRectBorder(rect, .{ .color = border });
        const value = zhu.i18n.get(if (enabled) .@"common.on" else .@"common.off");
        buttons.drawLabel(layout.pageOrigin, index, value);
    }
};
