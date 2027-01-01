pub const wide = 46;
pub const side = 7;
pub const across = 4;

pub fn height(x: f32, z: f32) f32 {
    const r = @sqrt(x * x + z * z);
    const rough = 0.22 * bumps(0.42 * x, 0.42 * z) + 0.07 * bumps(1.7 * x, 1.7 * z);
    return 0.03 * x + 0.8 * smooth(4, 17, r) + 5.5 * smooth(14, 34, r) + rough * smooth(2, 9, r) + 0.03 * bumps(2.4 * x, 2.4 * z) + 0.008 * bumps(11 * x, 11 * z);
}

fn bumps(x: f32, z: f32) f32 {
    return 0.5 * (@sin(x + 1.3 * @sin(0.7 * z + 1)) + @sin(0.83 * z + 1.1 * @sin(0.9 * x + 2)));
}

pub fn smooth(a: f32, b: f32, x: f32) f32 {
    const t = @min(@max((x - a) / (b - a), 0), 1);
    return t * t * (3 - 2 * t);
}
