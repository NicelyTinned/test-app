//! Input state: polled by scripts (`input.*`) and dispatched as events
//! (`game.pointer`, `game.key`). Mouse and touch are unified as pointers;
//! the mouse is always pointer id 0.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Phase {
    Down,
    Move,
    Up,
    Cancel,
}

impl Phase {
    pub fn as_str(self) -> &'static str {
        match self {
            Phase::Down => "down",
            Phase::Move => "move",
            Phase::Up => "up",
            Phase::Cancel => "cancel",
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Pointer {
    pub id: u64,
    pub x: f32,
    pub y: f32,
}

#[derive(Clone, Copy, Debug)]
pub enum InputEvent {
    Pointer { phase: Phase, id: u64, x: f32, y: f32 },
    Key { name: &'static str, down: bool },
}

#[derive(Default, Debug)]
pub struct InputState {
    pub pointers: Vec<Pointer>,
    pub pressed_pointer: Option<Pointer>,
    pub keys: Vec<&'static str>,
    pub keys_pressed: Vec<&'static str>,
    pub keys_released: Vec<&'static str>,
    pub events: Vec<InputEvent>,
    /// Last known mouse position (game coordinates), even when no button is down.
    pub mouse: (f32, f32),
    /// Scroll accumulated this frame.
    pub wheel: (f32, f32),
}

impl InputState {
    pub fn pointer_event(&mut self, phase: Phase, id: u64, x: f32, y: f32) {
        match phase {
            Phase::Down => {
                let p = Pointer { id, x, y };
                match self.pointers.iter_mut().find(|p| p.id == id) {
                    Some(slot) => *slot = p,
                    None => self.pointers.push(p),
                }
                self.pressed_pointer = Some(p);
            }
            Phase::Move => {
                if let Some(p) = self.pointers.iter_mut().find(|p| p.id == id) {
                    p.x = x;
                    p.y = y;
                } else {
                    // Moves for pointers that are not down (hover) are ignored.
                    return;
                }
            }
            Phase::Up | Phase::Cancel => self.pointers.retain(|p| p.id != id),
        }
        self.events.push(InputEvent::Pointer { phase, id, x, y });
    }

    pub fn key_event(&mut self, name: &'static str, down: bool) {
        let held = self.keys.contains(&name);
        if down && !held {
            self.keys.push(name);
            self.keys_pressed.push(name);
            self.events.push(InputEvent::Key { name, down: true });
        } else if !down && held {
            self.keys.retain(|k| *k != name);
            self.keys_released.push(name);
            self.events.push(InputEvent::Key { name, down: false });
        }
    }

    /// Clears per-frame edge state. Called by the engine at the end of a frame.
    pub fn end_frame(&mut self) {
        self.pressed_pointer = None;
        self.keys_pressed.clear();
        self.keys_released.clear();
        self.wheel = (0.0, 0.0);
    }

    pub fn key_held(&self, name: &str) -> bool {
        self.keys.iter().any(|k| *k == name)
    }
    pub fn key_just_pressed(&self, name: &str) -> bool {
        self.keys_pressed.iter().any(|k| *k == name)
    }
    pub fn key_just_released(&self, name: &str) -> bool {
        self.keys_released.iter().any(|k| *k == name)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pointer_lifecycle() {
        let mut i = InputState::default();
        i.pointer_event(Phase::Move, 1, 5.0, 5.0); // hover ignored
        assert!(i.events.is_empty());
        i.pointer_event(Phase::Down, 1, 10.0, 20.0);
        i.pointer_event(Phase::Move, 1, 11.0, 21.0);
        assert_eq!(i.pointers.len(), 1);
        assert_eq!(i.pointers[0].x, 11.0);
        assert!(i.pressed_pointer.is_some());
        i.end_frame();
        assert!(i.pressed_pointer.is_none());
        i.pointer_event(Phase::Up, 1, 11.0, 21.0);
        assert!(i.pointers.is_empty());
        assert_eq!(i.events.len(), 3);
    }

    #[test]
    fn key_edges_ignore_repeats() {
        let mut i = InputState::default();
        i.key_event("a", true);
        i.key_event("a", true);
        assert_eq!(i.events.len(), 1);
        assert!(i.key_held("a") && i.key_just_pressed("a"));
        i.end_frame();
        assert!(i.key_held("a") && !i.key_just_pressed("a"));
        i.key_event("a", false);
        assert!(!i.key_held("a") && i.key_just_released("a"));
    }
}
