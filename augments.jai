EAugment :: enum u16 {
    None :: 0;
    ChaosChain :: 1;
    GetEmClose :: 2;
    VampireShot :: 4;
    Mosquitify :: 8;
    MineDropper :: 16;
    AutoShooter :: 32;
}

AugmentInfo :: struct {
    name: string;
    desc: string;
    detail: string;
}

AUGMENTS_INFO :: AugmentInfo.[
    .{"Chaos Chain", "Hits fire a shot at", "a nearby enemy."},
    .{"Get 'em Close!", "Kills can spawn a vortex", "that pulls enemies in."},
    .{"Vampire Shot", "Heal for 10% of damage", "dealt by your bullets."},
    .{"Mosquitify", "Shrink, move faster", "and gain slow motion."},
    .{"Mine Dropper", "Kills can drop mines", "that explode on contact."},
    .{"Auto Shooter", "Fire automatically at", "the nearest enemy."}
];

AUGMENT_COUNT :: #run enum_names(EAugment).count - 1;

g_augmentBits: EAugment = .None;
g_augmentsPicked: int = 0;
g_augmentPickActive: bool;
g_augmentPickOptions: [3] int;
g_augmentPickHoverIndex: int = -1;
g_augmentPickHoverScale: [3] float;
g_augmentPickSelected: int = -1;
g_augmentPickConfirmTimer: float;
g_augmentPickRotation: float;
g_previousPickHovered: int = -1;

CARD_HOVER_SCALE :: 1.15;
CARD_HOVER_RADIUS :: 140.0;
CARD_ICON_SIZE_RADIUS :: 0.66;
CARD_WORLD_Y :: 0.0;
g_cardCount: int;

GetCardWorldPos :: (index: int) -> Vector3 {
    offset := (cast(float)index - 0.5 * cast(float)(g_cardCount - 1)) * 2.8;
    return Vector3.{offset, CARD_WORLD_Y, 0};
}

// Stagger the three palettes and keep each hue moving during hover.
GetCardColor :: (index: int, seconds: float) -> Vector4 {
    low := Vector4.{0.03, 0.40, 1.0, 1};
    high := Vector4.{0.04, 1.0, 0.74, 1};
    if index == 1 {
        low = .{1.0, 0.16, 0.09, 1};
        high = .{1.0, 0.79, 0.08, 1};
    }
    if index == 2 {
        low = .{0.42, 0.19, 1.0, 1};
        high = .{1.0, 0.24, 0.68, 1};
    }
    phase := cast(float)index * 2.0944;
    blend := 0.5 + 0.5 * cos(seconds * 1.65 + phase);
    tint := lerp(low, high, blend);
    beat := 0.5 + 0.5 * cos(seconds * 3.3 + phase);
    light := 0.70 + 0.26 * beat;
    if g_augmentPickActive && index == g_augmentPickHoverIndex light = 0.83 + 0.17 * beat;
    return .{tint.x * light, tint.y * light, tint.z * light, 1};
}

// Auto Shooter is reserved until its firing behavior exists.
AvailableAugments :: (pool: *[AUGMENT_COUNT]int) -> int {
    count := 0;
    for i : 0..AUGMENT_COUNT-1 {
        bit := cast(EAugment)(1 << i);
        if bit == .AutoShooter || (g_augmentBits & bit) continue;
        pool.*[count] = i;
        count += 1;
    }
    return count;
}

ShouldStartAugmentPick :: () -> bool {
    pool: [AUGMENT_COUNT]int;
    return g_waveNumber > 0 && g_waveNumber % 3 == 0 && g_isWaveCleared && !g_augmentPickActive && g_waveAnnouncementTimer <= 0 && AvailableAugments(*pool) > 0;
}

InitAugmentPick :: () {
    pool: [AUGMENT_COUNT]int;
    remaining := AvailableAugments(*pool);
    g_cardCount = min(remaining, 3);
    for i : 0..g_cardCount-1 {
        slot := min(remaining-1, RandIntInRange(0, remaining));
        g_augmentPickOptions[i] = pool[slot];
        remaining -= 1;
        pool[slot] = pool[remaining];
    }
    g_augmentPickHoverIndex = -1;
    g_augmentPickHoverScale[0] = 1.0;
    g_augmentPickHoverScale[1] = 1.0;
    g_augmentPickHoverScale[2] = 1.0;
    g_augmentPickSelected = -1;
    g_augmentPickConfirmTimer = 0;
    g_augmentPickRotation = 0;
    g_augmentPickActive = true;
}

DrawAugmentCardGlow :: (screenPos: Vector2, color: Vector4, scale: float) {
    glowColor := Vector4.{color.x, color.y, color.z, 0.15};
    DrawCircle(screenPos, 50.0 * scale, glowColor, 24);
    DrawCircle(screenPos, 35.0 * scale, Vector4.{color.x, color.y, color.z, 0.08}, 24);
}

PickerLine :: (font: *Simp.Dynamic_Font, label: string, x: float, y: float, tint: Vector4) {
    w := Simp.prepare_text(font, label);
    Simp.draw_prepared_text(font, xx (x - cast(float)w * 0.5), xx y, tint);
}

DrawPickerLabels :: () {
    sx := cast(float)g_windowWidth / cast(float)width;
    sy := cast(float)g_windowHeight / cast(float)height;
    pixels := max(12, cast(int)(32.0 * min(sx, sy) + 0.5));
    font := Simp.get_font_at_size("assets/fonts/Nova_Square", "NovaSquare-Regular.ttf", pixels);
    if !font font = g_font;
    view := mat4_look_at(DEFAULT_CAMERA_3D.position, DEFAULT_CAMERA_3D.target, DEFAULT_CAMERA_3D.up);
    proj := mat4_perspective(DEFAULT_CAMERA_3D.fov, cast(float)width / cast(float)height, DEFAULT_CAMERA_3D.near_clip, DEFAULT_CAMERA_3D.far_clip);
    vp := mat4_mul(proj, view);
    for i : 0..g_cardCount-1 {
        pos := project_vertex(GetCardWorldPos(i), vp, cast(float)width, cast(float)height);
        x := pos.x * sx;
        y := (pos.y - 196.0) * sy;
        info := AUGMENTS_INFO[g_augmentPickOptions[i]];
        PickerLine(font, info.name, x, y, .{0.96,0.98,1,1});
        alpha := clamp((g_augmentPickHoverScale[i] - 1.0) / (CARD_HOVER_SCALE - 1.0), 0.0, 1.0);
        if alpha < 0.01 continue;
        tint := Vector4.{0.82,0.90,1,alpha};
        gap := cast(float)pixels * 1.2;
        PickerLine(font, info.desc, x, y - gap, tint);
        PickerLine(font, info.detail, x, y - 2 * gap, tint);
    }
    prompt := "Choose an augment";
    if g_augmentPickSelected >= 0 prompt = "Selected!";
    PickerLine(font, prompt, cast(float)g_windowWidth * 0.5, cast(float)g_windowHeight * 0.15, .{0.94,0.96,1,1});
}

DrawAugmentPick :: (seconds: float) {
    if !g_augmentPickActive return;

    view := mat4_look_at(DEFAULT_CAMERA_3D.position, DEFAULT_CAMERA_3D.target, DEFAULT_CAMERA_3D.up);
    proj := mat4_perspective(DEFAULT_CAMERA_3D.fov, cast(float)width / cast(float)height, DEFAULT_CAMERA_3D.near_clip, DEFAULT_CAMERA_3D.far_clip);

    vp := mat4_mul(proj, view);

    for i : 0..g_cardCount-1 {
        worldPos := GetCardWorldPos(i);
        screenPos := project_vertex(worldPos, vp, cast(float)width, cast(float)height);
        
        color := GetCardColor(i, seconds);

        DrawAugmentCardGlow(screenPos, color, g_augmentPickHoverScale[i]);

        idx := g_augmentPickOptions[i];
        shapeType := idx % 3;
        if shapeType == 0 {
            draw_box_3d(worldPos, .{CARD_ICON_SIZE_RADIUS * g_augmentPickHoverScale[i], CARD_ICON_SIZE_RADIUS * g_augmentPickHoverScale[i], CARD_ICON_SIZE_RADIUS * g_augmentPickHoverScale[i]}, .{0, g_augmentPickRotation, g_augmentPickRotation * 0.3}, color, DEFAULT_CAMERA_3D, cast(float)width, cast(float)height);
        }
        else if shapeType == 1 {
            draw_sphere_3d(worldPos, CARD_ICON_SIZE_RADIUS * g_augmentPickHoverScale[i], color, DEFAULT_CAMERA_3D, cast(float)width, cast(float)height);
        }
        else {
            draw_prism_3d(worldPos, CARD_ICON_SIZE_RADIUS * g_augmentPickHoverScale[i], CARD_ICON_SIZE_RADIUS * g_augmentPickHoverScale[i] * 1.5, .{0, g_augmentPickRotation, g_augmentPickRotation * 0.3}, color, DEFAULT_CAMERA_3D, cast(float)width, cast(float)height);
        }
    }
}

UpdateAugmentPick :: (delta: float) {
    if !g_augmentPickActive return;

    g_augmentPickRotation += delta * 0.6;

    if g_augmentPickSelected >= 0 {
        g_augmentPickConfirmTimer -= delta;
        if g_augmentPickConfirmTimer <= 0 {
            g_augmentPickActive = false;
            StartNewWave();
        }
        return;
    }

    view := mat4_look_at(DEFAULT_CAMERA_3D.position, DEFAULT_CAMERA_3D.target, DEFAULT_CAMERA_3D.up);
    proj := mat4_perspective(DEFAULT_CAMERA_3D.fov, cast(float)width / cast(float)height, DEFAULT_CAMERA_3D.near_clip, DEFAULT_CAMERA_3D.far_clip);

    vp := mat4_mul(proj, view);
    g_previousPickHovered := g_augmentPickHoverIndex;
    
    g_augmentPickHoverIndex = -1;
    closestDist := CARD_HOVER_RADIUS;

    for i : 0..g_cardCount-1 {
        worldPos := GetCardWorldPos(i);
        screenPos := project_vertex(worldPos, vp, cast(float)width, cast(float)height);
        dist := magnitude(g_mousePosition - screenPos);
        if dist < closestDist {
            closestDist = dist;
            g_augmentPickHoverIndex = i;
        }
    }

    for i : 0..g_cardCount-1 {
        targetScale : float = 1.0;
        if i == g_augmentPickHoverIndex targetScale = CARD_HOVER_SCALE;
        g_augmentPickHoverScale[i] += (targetScale - g_augmentPickHoverScale[i]) * delta * 8.0;
        
        
    }
    
    if g_augmentPickHoverIndex >= 0 && (g_augmentPickHoverIndex != g_previousPickHovered){
        MultiSoundPlayerPlay(*g_soundPlayer, g_augmentHoveringSfx);
    }

    if g_augmentPickHoverIndex >= 0 && (g_inputStateThisFrame & .MousePressedLeft) {
        g_augmentPickSelected = g_augmentPickHoverIndex;
        g_augmentPickConfirmTimer = 0.5;

        
        MultiSoundPlayerPlay(*g_soundPlayer, g_augmentSelectionSfx);
        augmentBit := cast(EAugment)(1 << g_augmentPickOptions[g_augmentPickSelected]);
        g_augmentBits |= augmentBit;
        g_augmentsPicked += 1;
    }
}
