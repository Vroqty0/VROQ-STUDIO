//! Frame-accurate time math shared by preview, editor and export.
//!
//! Time is stored in the project as integer microseconds. Frame rates are
//! rationals (num/den) so 29.97 (30000/1001) is exact.

/// Frame rate as a rational number.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FrameRate {
    pub num: u32,
    pub den: u32,
}

impl FrameRate {
    pub fn new(num: u32, den: u32) -> Option<Self> {
        if num == 0 || den == 0 {
            None
        } else {
            Some(Self { num, den })
        }
    }

    /// Nominal integer frames per second used for timecode display (29.97 -> 30).
    pub fn nominal(&self) -> u64 {
        (self.num as u64).div_ceil(self.den as u64)
    }
}

/// Index of the frame that is displayed at time `us` (floor).
pub fn us_to_frame(us: i64, fr: FrameRate) -> i64 {
    let n = us as i128 * fr.num as i128;
    let d = 1_000_000i128 * fr.den as i128;
    n.div_euclid(d) as i64
}

/// First whole microsecond that belongs to frame `frame` (ceiling), so that
/// `us_to_frame(frame_to_us(f)) == f` holds for every rate.
pub fn frame_to_us(frame: i64, fr: FrameRate) -> i64 {
    let n = frame as i128 * 1_000_000i128 * fr.den as i128;
    let d = fr.num as i128;
    let q = n.div_euclid(d);
    let r = n.rem_euclid(d);
    (if r > 0 { q + 1 } else { q }) as i64
}

/// Snap a time to the start of the frame it falls in.
pub fn snap_to_frame(us: i64, fr: FrameRate) -> i64 {
    frame_to_us(us_to_frame(us, fr), fr)
}

/// HH:MM:SS:FF timecode (non drop-frame) for display.
pub fn format_timecode(us: i64, fr: FrameRate) -> String {
    let neg = us < 0;
    let frame = us_to_frame(us.abs(), fr) as u64;
    let fps = fr.nominal().max(1);
    // Use nominal fps for the HH:MM:SS:FF split (standard NDF behaviour).
    let ff = frame % fps;
    let total_s = frame / fps;
    let s = total_s % 60;
    let m = (total_s / 60) % 60;
    let h = total_s / 3600;
    format!(
        "{}{:02}:{:02}:{:02}:{:02}",
        if neg { "-" } else { "" },
        h,
        m,
        s,
        ff
    )
}

/// Result of splitting a clip at a timeline position.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SplitResult {
    /// Duration (µs) of the left part.
    pub left_duration_us: i64,
    /// Source in-point (µs) of the right part.
    pub right_source_in_us: i64,
    /// Duration (µs) of the right part.
    pub right_duration_us: i64,
}

/// Split a clip that starts at `clip_start_us` on the timeline, reads from
/// `source_in_us` and lasts `duration_us`, at timeline time `at_us`.
/// The split point is snapped to a frame boundary. Returns None if the split
/// would produce an empty part.
pub fn split_clip(
    clip_start_us: i64,
    source_in_us: i64,
    duration_us: i64,
    at_us: i64,
    fr: FrameRate,
) -> Option<SplitResult> {
    let at = snap_to_frame(at_us, fr);
    let left = at - clip_start_us;
    if left <= 0 || left >= duration_us {
        return None;
    }
    Some(SplitResult {
        left_duration_us: left,
        right_source_in_us: source_in_us + left,
        right_duration_us: duration_us - left,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const FPS30: FrameRate = FrameRate { num: 30, den: 1 };
    const NTSC: FrameRate = FrameRate {
        num: 30000,
        den: 1001,
    };

    #[test]
    fn frames_round_trip() {
        for f in [0i64, 1, 29, 30, 1799, 123_456] {
            assert_eq!(us_to_frame(frame_to_us(f, FPS30), FPS30), f);
            assert_eq!(us_to_frame(frame_to_us(f, NTSC), NTSC), f);
        }
    }

    #[test]
    fn timecode() {
        assert_eq!(format_timecode(0, FPS30), "00:00:00:00");
        assert_eq!(format_timecode(1_000_000, FPS30), "00:00:01:00");
        assert_eq!(format_timecode(3_723_500_000, FPS30), "01:02:03:15");
        assert_eq!(format_timecode(-1_000_000, FPS30), "-00:00:01:00");
    }

    #[test]
    fn split() {
        let r = split_clip(1_000_000, 0, 4_000_000, 2_010_000, FPS30).unwrap();
        // 2.01s snaps to frame 60 = 2.0s
        assert_eq!(r.left_duration_us, 1_000_000);
        assert_eq!(r.right_source_in_us, 1_000_000);
        assert_eq!(r.right_duration_us, 3_000_000);
        assert!(split_clip(1_000_000, 0, 4_000_000, 1_000_000, FPS30).is_none());
        assert!(split_clip(1_000_000, 0, 4_000_000, 5_000_000, FPS30).is_none());
    }

    #[test]
    fn invalid_rate() {
        assert!(FrameRate::new(0, 1).is_none());
        assert!(FrameRate::new(30, 0).is_none());
    }
}
