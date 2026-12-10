use std::collections::HashSet;

const COMMIT_DISTANCE: f32 = 0.005;

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum FingerAction {
    Down { x: f32, y: f32 },
    Move { x: f32, y: f32 },
    Up,
}

#[derive(Debug)]
struct Stroke {
    id: u32,
    start_x: f32,
    start_y: f32,
    committed: bool,
}

#[derive(Debug, Default)]
pub struct FingerDrawing {
    enabled: bool,
    touches: HashSet<u32>,
    stroke: Option<Stroke>,
}

impl FingerDrawing {
    pub fn set_enabled(&mut self, enabled: bool) -> Vec<FingerAction> {
        self.enabled = enabled;
        if enabled {
            Vec::new()
        } else {
            self.abort_stroke()
        }
    }

    pub fn touch_down(&mut self, id: u32, x: f32, y: f32) -> Vec<FingerAction> {
        self.touches.insert(id);
        let actions = self.abort_stroke();
        if self.enabled && self.touches.len() == 1 {
            self.stroke = Some(Stroke {
                id,
                start_x: x,
                start_y: y,
                committed: false,
            });
        }
        actions
    }

    pub fn touch_move(&mut self, id: u32, x: f32, y: f32) -> Vec<FingerAction> {
        let Some(stroke) = self.stroke.as_mut().filter(|s| s.id == id) else {
            return Vec::new();
        };
        if stroke.committed {
            return vec![FingerAction::Move { x, y }];
        }
        if (x - stroke.start_x).hypot(y - stroke.start_y) < COMMIT_DISTANCE {
            return Vec::new();
        }
        stroke.committed = true;
        vec![
            FingerAction::Down {
                x: stroke.start_x,
                y: stroke.start_y,
            },
            FingerAction::Move { x, y },
        ]
    }

    pub fn touch_up(&mut self, id: u32) -> Vec<FingerAction> {
        self.touches.remove(&id);
        let Some(stroke) = self.stroke.take_if(|s| s.id == id) else {
            return Vec::new();
        };
        if stroke.committed {
            return vec![FingerAction::Up];
        }
        vec![
            FingerAction::Down {
                x: stroke.start_x,
                y: stroke.start_y,
            },
            FingerAction::Up,
        ]
    }

    pub fn cancel(&mut self) -> Vec<FingerAction> {
        self.touches.clear();
        self.abort_stroke()
    }

    fn abort_stroke(&mut self) -> Vec<FingerAction> {
        match self.stroke.take() {
            Some(stroke) if stroke.committed => vec![FingerAction::Up],
            _ => Vec::new(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use FingerAction::*;

    fn enabled() -> FingerDrawing {
        let mut finger = FingerDrawing::default();
        finger.set_enabled(true);
        finger
    }

    #[test]
    fn disabled_produces_nothing() {
        let mut finger = FingerDrawing::default();
        assert!(finger.touch_down(0, 0.1, 0.1).is_empty());
        assert!(finger.touch_move(0, 0.5, 0.5).is_empty());
        assert!(finger.touch_up(0).is_empty());
    }

    #[test]
    fn drag_draws_from_the_first_contact() {
        let mut finger = enabled();
        assert!(finger.touch_down(0, 0.1, 0.1).is_empty());
        assert!(finger.touch_move(0, 0.101, 0.1).is_empty());
        assert_eq!(
            finger.touch_move(0, 0.2, 0.1),
            vec![Down { x: 0.1, y: 0.1 }, Move { x: 0.2, y: 0.1 }]
        );
        assert_eq!(
            finger.touch_move(0, 0.3, 0.1),
            vec![Move { x: 0.3, y: 0.1 }]
        );
        assert_eq!(finger.touch_up(0), vec![Up]);
    }

    #[test]
    fn tap_draws_a_dot() {
        let mut finger = enabled();
        finger.touch_down(0, 0.1, 0.2);
        assert_eq!(finger.touch_up(0), vec![Down { x: 0.1, y: 0.2 }, Up]);
    }

    #[test]
    fn two_finger_gesture_leaves_no_ink() {
        let mut finger = enabled();
        assert!(finger.touch_down(0, 0.1, 0.1).is_empty());
        assert!(finger.touch_down(1, 0.5, 0.5).is_empty());
        assert!(finger.touch_move(0, 0.3, 0.3).is_empty());
        assert!(finger.touch_move(1, 0.7, 0.7).is_empty());
        assert!(finger.touch_up(1).is_empty());
        assert!(finger.touch_move(0, 0.4, 0.4).is_empty());
        assert!(finger.touch_up(0).is_empty());
    }

    #[test]
    fn second_finger_ends_the_stroke() {
        let mut finger = enabled();
        finger.touch_down(0, 0.1, 0.1);
        finger.touch_move(0, 0.2, 0.2);
        assert_eq!(finger.touch_down(1, 0.5, 0.5), vec![Up]);
        assert!(finger.touch_up(0).is_empty());
    }

    #[test]
    fn cancel_and_disable_lift_the_pen() {
        let mut finger = enabled();
        finger.touch_down(0, 0.1, 0.1);
        finger.touch_move(0, 0.2, 0.2);
        assert_eq!(finger.cancel(), vec![Up]);
        finger.touch_down(0, 0.1, 0.1);
        finger.touch_move(0, 0.2, 0.2);
        assert_eq!(finger.set_enabled(false), vec![Up]);
        assert!(finger.touch_up(0).is_empty());
    }
}
