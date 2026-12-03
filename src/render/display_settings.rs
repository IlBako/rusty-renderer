pub(super) struct DisplaySettings {
    exposure: f32,
}

impl DisplaySettings {
    pub(super) fn new(exposure: f32) -> Self {
        Self { exposure }
    }

    pub(super) fn exposure(&self) -> f32 {
        self.exposure
    }

    pub(super) fn change_exposure(&mut self, new_value: f32) {
        self.exposure = new_value;
    }
}
