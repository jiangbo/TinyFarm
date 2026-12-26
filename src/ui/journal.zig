const std = @import("std");
const zhu = @import("zhu");
const World = @import("ecs").World;

const component = @import("../component.zig");
const config = @import("../config.zig");
const resource = @import("../resource.zig");

const widget = zhu.extend.widget;
const Nav = widget.Nav;
const Direction = zhu.Direction;
const spatial = zhu.extend.spatial;
const Rect = zhu.Rect;

const layout: struct {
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
        markers: zhu.enums.FieldStruct(map.Kind, map.MarkerStyle),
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
        on: options.Toggle,
        off: options.Toggle,
    },
} = @import("journal.zon");

pub const quest = struct {
    const Quest = config.Quest;
    const Entry = resource.Quest.Entry;
    const style = layout.quest;

    pub fn draw(world: *const World, origin: zhu.Vector2) void {
        const quests = world.getResource(resource.Quest);
        const ids = std.enums.values(Quest.Id);
        var pos = origin;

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

pub const map = struct {
    const Vector = zhu.Vector2;
    const style = layout.map;
    const MarkerStyle = struct { image: zhu.Image.Name, color: zhu.Color };
    const markerStyles = zhu.enums.array.fromFields(Kind, MarkerStyle, style.markers);

    const Preview = component.map.Preview;
    const Sprite = component.render.Sprite;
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
    var frame: Rect = undefined;
    var preview: Rect = undefined;
    var scale: f32 = undefined;

    pub fn open(world: *World, origin: Vector) void {
        frame = style.frame.offset(origin);
        const area = world.getResource(resource.Map);
        const size = area.grid.size();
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
        if (!zhu.mouse.takeHover(rect)) return false;
        zhu.mouse.style(.pointer);
        return zhu.mouse.moved;
    }

    pub fn update(world: *World, delta: f32, nav: Nav) ?Direction {
        world.getResource(resource.Map).advanceAnimations(delta);
        var objects = world.query(.{ Preview, zhu.SheetAnimator, Sprite });
        while (objects.next()) |row| {
            const animator = row.getPtr(zhu.SheetAnimator);
            // 只推进循环的环境动画，受击和开箱动画随世界暂停。
            if (!animator.loop) continue;
            if (animator.update(delta))
                row.getPtr(Sprite).image = animator.image();
        }

        _, const views = world.slice(MarkerView);
        defer {
            const step = delta / 0.08;
            for (views, 0..) |*marker, index| {
                const change = if (index == selected) step else -step;
                marker.highlight = std.math.clamp(marker.highlight + change, 0, 1);
            }
        }
        // 选中的图标最后绘制，重叠时优先命中。
        if (pointed(views[selected].rect)) return null;
        for (views, 0..) |marker, index| {
            if (index != selected and pointed(marker.rect)) {
                selected = index;
                return null;
            }
        }
        const direction = nav.direction() orelse return null;
        const previous = selected;
        var search = spatial.DirectionalSearch.init(views[selected].rect, direction);
        for (views, 0..) |marker, index| {
            if (search.consider(marker.rect)) selected = index;
        }
        return if (selected == previous) direction else null;
    }

    pub fn draw(world: *const World, origin: zhu.Vector2) void {
        const area = world.getResource(resource.Map);
        style.title.drawI18n(area.id.name(), origin);
        zhu.batch.drawShape(frame, .{ .color = style.background });
        drawPreview(world, area);
        zhu.batch.drawRectBorder(frame, .{ .color = style.border });
        _, const views = world.slice(MarkerView);
        const active = &views[selected];
        var iter = std.mem.reverseIterator(views);
        while (iter.nextPtr()) |view| {
            if (view != active) view.drawIcon(false);
        }
        active.drawIcon(true);
        const pos = origin.add(style.detail);
        style.title.drawText(active.title, pos);
        style.category.drawI18n(active.category, pos.addX(frame.size.x));
        switch (active.description) {
            .mapName => style.description.drawI18n(area.id.name(), pos),
            .text => |key| style.description.drawI18n(key, pos),
            .progress => |id| {
                const entry = world.getResource(resource.Quest).get(id);
                const data = config.Quest.get(id);
                var buffer: [1024]u8 = undefined;
                const text = quest.progressText(&buffer, data, entry);
                style.description.drawText(text, pos);
            },
        }
    }

    fn drawPreview(world: *const World, area: *const resource.Map) void {
        const old = zhu.batch.useScissor(preview);
        defer _ = zhu.batch.useScissor(old);
        if (area.props.backgroundColor) |color| {
            zhu.batch.drawShape(preview, .{ .color = color });
        }

        const transform: zhu.batch.ModifyOption = .{
            .offset = preview.min,
            .scale = scale,
        };
        // 学校的背景和前景是图片层，预览只显示阻挡瓦片。
        if (area.id == .school) return area.drawSolid(transform);
        area.drawBack(transform);
        area.drawSolid(transform);

        const render = component.render;
        const visible = .{ component.Position, Sprite, Preview };
        var query = world.queryBy(render.Render, visible, .{render.Hidden});
        while (query.next()) |row| {
            const sprite = row.get(Sprite);
            const position = row.get(component.Position).add(sprite.offset);
            const size = sprite.size orelse sprite.image.size;
            const pos = preview.min.add(position.scale(scale));
            zhu.batch.drawImage(sprite.image, pos, .{
                .size = size.scale(scale),
                .color = row.get(render.Render).color,
                .flip = .{ .x = sprite.flip },
            });
        }
        area.drawFront(transform);
    }
};

pub const options = struct {
    const Toggle = struct {
        background: zhu.Color,
        hover: zhu.Color,
        border: zhu.Color,
    };
    const style = layout.options;
    const speedPrev = 3;
    const speedNext = 4;
    var buttons = style.buttons;

    pub fn open() void {
        buttons.reset();
    }

    pub fn update(world: *World, origin: zhu.Vector2, input: Nav) ?Direction {
        // 最后一行的两个箭头左右切换，向上都回到光标记忆。
        const direction = input.direction();
        const selected = buttons.selected.?;
        var nav = input;
        nav.left = direction == .left and selected == speedNext;
        nav.right = direction == .right and selected == speedPrev;
        nav.up = direction == .up;
        nav.down = direction == .down and selected < speedPrev;
        if (nav.up and selected == speedNext) buttons.selected = speedPrev;
        const event = buttons.update(origin, .{
            .nav = nav,
            .selectOnHover = true,
        }) orelse {
            if (buttons.selected != selected) return null;
            return direction;
        };

        const settings = world.getResource(resource.Settings);
        var battle = settings.battle;
        switch (event) {
            0 => battle.showDamagePopup = !battle.showDamagePopup,
            1 => battle.showEnemyHpBar = !battle.showEnemyHpBar,
            2 => battle.cursorMemory = !battle.cursorMemory,
            speedPrev => battle.speedIndex -%= 1,
            speedNext => battle.speedIndex +%= 1,
            else => unreachable,
        }
        settings.setBattle(battle);
        return null;
    }

    pub fn draw(world: *const World, origin: zhu.Vector2, focused: bool) void {
        const battle = world.getResource(resource.Settings).battle;
        buttons.showSelected = switch (zhu.input.lastDevice) {
            .keyboard, .gamepad => focused,
            .mouse, .touch => false,
        };
        drawToggle(origin, 0, .@"options.damage_popups", battle.showDamagePopup);
        drawToggle(origin, 1, .@"options.enemy_hp_bar", battle.showEnemyHpBar);
        drawToggle(origin, 2, .@"options.cursor_memory", battle.cursorMemory);

        buttons.drawImage(origin);
        const left = buttons.items[speedPrev].shape.center();
        const right = buttons.items[speedNext].shape.center();
        const center = origin.add(left.add(right).scale(0.5));
        const labelPos = origin.addY(left.y);
        style.label.drawI18n(.@"options.battle_speed", labelPos);
        style.speed.drawFmt("x{d:.1}", .{battle.animationSpeed()}, center);
    }

    fn drawToggle(
        origin: zhu.Vector2,
        index: usize,
        label: zhu.i18n.Name,
        enabled: bool,
    ) void {
        const button = buttons.items[index];
        const state = buttons.buttonState(index);
        const visual = buttons.buttonStyle(index).get(state);
        const colors = if (enabled) style.on else style.off;
        const background = if (state == .hover) colors.hover else colors.background;
        const border = if (state == .selected) style.selectedBorder else colors.border;
        const rect = button.shape.rect.offset(origin.add(visual.offset));
        const labelPos = origin.addY(button.shape.center().y);
        style.label.drawI18n(label, labelPos);
        zhu.batch.drawShape(rect, .{ .color = background });
        zhu.batch.drawRectBorder(rect, .{ .color = border });
        const value = zhu.i18n.get(if (enabled) .@"common.on" else .@"common.off");
        buttons.drawLabel(origin, index, value);
    }
};
