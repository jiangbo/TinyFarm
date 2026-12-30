const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("config.zig");
const Vector2 = zhu.Vector2;
pub const Position = zhu.Vector2;

pub const motion = struct {
    pub const Velocity = struct { value: Vector2 = .zero };

    pub const Shape = zhu.Shape;
    pub const Blocking = struct {};
};

pub const render = struct {
    pub const Sprite = struct {
        image: zhu.Image,
        offset: zhu.Vector2 = .zero,
        size: ?zhu.Vector2 = null,
        flip: bool = false,
    };

    pub const Layer = enum(i16) {
        ground = 0,
        crop = 10,
        actor = 20,
    };

    pub const Render = struct {
        layer: Layer = .actor,
        depth: f32 = 0,
        color: zhu.Color = .white,
    };

    pub const YSort = struct {};
    pub const Hidden = struct {};
};

pub const map = struct {
    // 枚举名与 Tiled 地图的 target_map 配置一致。
    pub const Id = config.MapId;

    pub const Preview = struct {};

    pub const Marker = struct {
        // 地图页按此顺序排列标记，默认选中玩家之后的第一个地点。
        pub const Kind = enum { player, ready, objective, offer, shop, rest, npc };

        pub const Description = union(enum) {
            mapName,
            text: zhu.i18n.Name,
            progress: config.Quest.Id,
        };

        kind: Kind,
        // 固定地点使用地图坐标，玩家使用实体当前位置和自定义名称。
        position: ?Position = null,
        title: ?zhu.i18n.Name = null,
        category: zhu.i18n.Name,
        description: Description,
    };

    pub const Encounter = struct {
        id: u32,
        troop: config.Troop,
        respawnOnReload: bool,
        cooldown: f32 = 0,
    };

    pub const Trigger = struct {
        rect: zhu.Rect,
        selfId: i32,
        targetId: i32,
        targetMap: Id,
        spawn: zhu.Vector2,
    };

    pub const Transition = struct {
        target: Id,
        targetId: i32,
        facing: actor.Facing,
    };

    pub const SolidRange = struct { start: usize, count: usize };
};

pub const actor = struct {
    pub const AnimalEnum = config.AnimalId;
    pub const Action = config.Action;
    pub const Animations = std.EnumMap(Action, zhu.Animation);
    pub const Pose = struct { action: Action = .idle, row: u8 = 0 };

    pub const Player = struct {};
    pub const Npc = struct {
        name: ?zhu.i18n.Name = null,
        portrait: ?zhu.Image.Name = null,
        dialog: []const zhu.i18n.Name = &.{},
    };
    pub const Interact = struct {
        pub const Cooldown = struct { timer: zhu.Timer };
    };
    pub const Animal = AnimalEnum;
    pub const Character = config.CharacterId;
    pub const Shop = config.Shop.Id;
    pub const Quest = config.Quest.Id;
    pub const Recruit = config.Actor.Id;
    pub const Facing = enum { down, up, left, right };
    pub const Actor = struct {
        action: Action = .idle,
        facing: Facing = .down,
        rows: [4]i8 = .{ 1, 2, -3, 3 },
        animations: *const Animations = &.empty,

        pub fn animation(self: Actor) zhu.Animation {
            return self.animations.getAssertContains(self.action);
        }

        pub fn flip(self: Actor) bool {
            return self.rows[@backingInt(self.facing)] < 0;
        }

        pub fn frameRow(self: Actor) u8 {
            const raw = self.rows[@backingInt(self.facing)];
            std.debug.assert(raw != 0);
            return @intCast(@abs(raw) - 1);
        }
    };
    pub const Busy = struct {};

    // 动画到达可结算帧时挂上，farm 系统消费后立即移除。
    pub const UseFrame = struct {};

    // 点击瞬间锁定的使用意图，避免关键帧时再读取变化后的快捷栏。
    pub const WantUse = struct { item: item.Id, target: Vector2 };

    pub const Wander = struct {
        home: zhu.Vector2 = .zero,
        radius: f32 = 0,
        speed: f32 = 0,
        target: zhu.Vector2 = .zero,
        waitTimer: f32 = 0,
        moving: bool = false,
        minWait: f32 = 0.6,
        maxWait: f32 = 1.8,
        lastDistance2: f32 = 0,
        stuckTimer: f32 = 0,
        stuckReset: f32 = 1.0,
    };

    // 生活状态：挂上后会按时间在普通、睡觉、进食之间切换。
    pub const Life = struct {
        pub const State = enum { normal, sleep, eat };
        // 进食间隔上限，实际等待在一半到该值之间随机。
        pub const eatInterval: f32 = 8.0;
        // 单次进食时长上限，实际时长在一半到该值之间随机。
        pub const eatDuration: f32 = 2.0;

        state: State = .normal,
        // normal 时表示进食冷却，eat 时表示剩余进食时间。
        timer: f32 = 0,
    };

    // 仅在交谈期间挂载，跨时段时保持本次对白和后续动作不变。
    pub const Dialog = struct {
        lines: []const zhu.i18n.Name,
        onFinish: union(enum) {
            none,
            shop: Shop,
            offer: Quest,
            turnIn: Quest,
            recruit: Recruit,
        } = .none,
        progress: ?Progress = null,
        index: usize = 0, // 当前显示到第几行

        pub const Progress = struct {
            current: u32,
            required: u32,
        };

        pub const closeDist: f32 = 48.0; // 自动关闭对话的距离
    };
};

pub const farm = struct {
    pub const Ground = enum { dry, wet };
    pub const GrowthEnum = config.Growth;
    pub const CropEnum = config.CropId;

    pub const Crop = struct {
        stage: GrowthEnum = .seed,
        kind: CropEnum = .strawberry,
        next: f32 = 0,
        watered: bool = false,

        pub fn advanceOneDay(self: *Crop, wateredToday: bool) bool {
            if (self.stage == .mature) return false;
            self.next -= if (wateredToday) 2 else 1;
            if (self.next > 0) return false;

            self.stage = zhu.enums.next(self.stage);
            self.next = config.cropStage(self.kind, self.stage).duration;
            return true;
        }
    };
};

pub const ui = struct {
    pub const Target = struct {
        position: zhu.Vector2 = .zero,
        color: zhu.Color = .rgba(0, 255, 0, 51),
        active: bool = false,
    };
};

pub const item = struct {
    pub const Id = config.Item.Id;
    pub const Product = config.Item.Product;

    pub const Pickup = struct { item: Id, count: u32 = 1 };

    pub const PickupMotion = struct {
        start: zhu.Vector2 = .zero,
        target: zhu.Vector2 = .zero,
        timer: zhu.Timer = .init(0.22),
    };
    pub const Counts = std.EnumArray(Id, u32);

    // items 记录尚未领取的物品数量。
    pub const Chest = struct {
        opened: bool = false,
        items: Counts = .initFill(0),
    };
};

pub const time = struct {
    // 四个时段中，深夜为 20:00 至次日 04:00。
    pub const Period = enum { dawn, day, dusk, deepNight };
};

pub const light = struct {
    pub const Point = config.PointLight;

    pub const Spot = struct {
        radius: f32 = 128,
        direction: zhu.Vector2 = .xy(0, -1),
        color: zhu.Color = .rgba(255, 184, 87, 255),
        intensity: f32 = 1.0,
    };

    pub const Emissive = struct {
        size: zhu.Vector2,
        color: zhu.Color = .rgba(255, 220, 140, 255),
        intensity: f32 = 1.0,
    };

    pub const Enabled = struct {};
    pub const Night = struct {};
    pub const Day = struct {};
    pub const Pending = struct {};
};

pub const sound = struct {
    pub const Id = zhu.audio.Name;

    // 发声请求标记：音效系统播放后立即移除。
    pub const Emit = struct {};

    pub const Voice = struct {
        probability: f32,
        coolDown: f32,
        remaining: f32 = 0,
    };
};

// 事件类型：系统间通信的一次性消息
pub const event = struct {
    pub const OpenPopup = union(enum) {
        rest,
        closet,
        shop: actor.Shop,
        quest: QuestOffer,
        recruit: RecruitOffer,

        pub const QuestOffer = struct {
            id: actor.Quest,
            speaker: zhu.i18n.Name,
        };

        pub const RecruitOffer = struct {
            actor: actor.Recruit,
            target: ecs.Entity,
        };
    };

    pub const Rest = struct { hours: u8 };
    pub const DayNightChanged = struct {};
    pub const DayChanged = struct { day: u32 };
    pub const PeriodChanged = struct {
        day: u32,
        hour: u8,
        period: time.Period,
    };

    pub const SoundPlay = struct { id: sound.Id };
};
