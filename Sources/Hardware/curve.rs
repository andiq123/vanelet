// One update every 500 ms in confirmed Smart mode. The controller enforces
// hardware limits and recovery independently of this demand calculation.
#[repr(C)]
pub struct Curve {
    previous: f64,
    older: f64,
    filtered: f64,
    stable: f64,
    rise: f64,
    cool_ticks: u32,
    rising: bool,
    max_cooling: bool,
}

#[no_mangle]
pub extern "C" fn smart_curve_step(
    state: &mut Curve,
    input: f64,
    minimum: f64,
    current: f64,
) -> f64 {
    // Median-of-three rejects an isolated hot or cold reading.
    let stable = state
        .older
        .min(state.previous)
        .max(state.older.max(state.previous).min(input));
    state.older = state.previous;
    state.previous = input;

    // A rising median gets up to 3°C of headroom. Decay the lead when level,
    // drop it when cooling and never extrapolate a single raw spike.
    let delta = stable - state.stable;
    state.stable = stable;
    state.rise = if delta < 0. {
        0.
    } else {
        (state.rise * 0.5 + delta * 0.5).min(3.)
    };
    state.rising = stable >= 65. && state.rise >= 1.25;
    let gain = if stable <= state.filtered {
        0.12
    } else if state.rising {
        0.5
    } else {
        0.32
    };
    state.filtered += gain * (stable - state.filtered);

    state.max_cooling = stable >= 80.;
    if state.max_cooling {
        state.cool_ticks = 0;
        return 7826.;
    }
    let demand = state.filtered + if state.rising { state.rise } else { 0. };
    let base = (minimum + 300.).min(7826.);
    let fraction = ((demand - 55.) / 25.).clamp(0., 1.);
    let target = (base + fraction * (7826. - base)).round();
    if target < current - 150. {
        state.cool_ticks = (state.cool_ticks + 1).min(8);
        if state.cool_ticks == 8 {
            return target.max(current - 80.);
        }
        return current;
    }
    state.cool_ticks = 0;
    if target < current + 100. {
        return current;
    }
    target.min(current + if state.rising || stable >= 73. { 500. } else { 300. })
}
