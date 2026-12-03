use std::sync::Arc;

use glam::Vec3;
use wgpu::{Instance, Texture, TextureView};
use winit::window::Window;

use crate::{
    render::{Display, Gpu, Tracer, create_output_texture},
    scene::{Camera, Scene},
    utils::{FpsCounter, Rng},
};

pub(crate) struct State {
    pub(crate) window: Arc<Window>,
    gpu: Gpu,
    display: Display,
    tracer: Tracer,
    output_texture: Texture,
    output_view: TextureView,
    camera: Camera,
    scene: Scene,
    fps: FpsCounter,
    rng: Rng,
}

impl State {
    pub(crate) fn new(window: Arc<Window>, instance: &Instance) -> anyhow::Result<Self> {
        let size = window.inner_size();

        let gpu = Gpu::new(window.clone(), instance)?;

        let (output_texture, output_view) =
            create_output_texture(&gpu.device, (size.width, size.height));

        let display = Display::new(&gpu.device, gpu.surface_format(), &output_view);
        display.upload_display_settings(&gpu.queue);

        let camera = Camera::new(Vec3::new(0.0, 0.0, -3.0), 5.0, 60.0_f32.to_radians());

        let scene = Scene::demo();

        let mut tracer = Tracer::new(&gpu.device, &output_view, (size.width, size.height));
        tracer.upload_scene(&gpu.device, &gpu.queue, &scene);

        Ok(Self {
            window,
            gpu,
            display,
            tracer,
            output_texture,
            output_view,
            camera,
            scene,
            fps: FpsCounter::new(),
            rng: Rng::from_clock(),
        })
    }

    pub(crate) fn resize(&mut self, width: u32, height: u32) {
        if width == 0 || height == 0 {
            return;
        }
        self.gpu.resize(width, height);

        (self.output_texture, self.output_view) =
            create_output_texture(&self.gpu.device, (width, height));

        self.display
            .rebuild_bind_group(&self.gpu.device, &self.output_view);

        self.tracer
            .resize(&self.gpu.device, &self.output_view, (width, height));

        self.window.request_redraw();
    }

    pub(crate) fn render(&mut self) -> anyhow::Result<()> {
        let size = self.window.inner_size();
        if size.width == 0 || size.height == 0 {
            return Ok(());
        }
        self.window.request_redraw();

        let Some(output) = self.gpu.next_frame()? else {
            return Ok(());
        };

        self.tracer.upload_camera(&self.gpu.queue, &self.camera);

        self.tracer.upload_render_params(&self.gpu.queue);

        let surface_view = output
            .texture
            .create_view(&wgpu::TextureViewDescriptor::default());

        let mut encoder = self
            .gpu
            .device
            .create_command_encoder(&wgpu::CommandEncoderDescriptor {
                label: Some("Render encoder"),
            });

        self.tracer
            .create_compute_pass(&mut encoder, &self.output_texture);

        self.display.create_render_pass(&mut encoder, &surface_view);

        self.gpu.queue.submit([encoder.finish()]);
        self.gpu.queue.present(output);

        if let Some(fps) = self.fps.frame() {
            self.window
                .set_title(&format!("Rusty Renderer | {fps:.1} FPS"));
        }

        Ok(())
    }

    pub(crate) fn pan(&mut self, dx: f64, dy: f64) {
        self.camera.pan(dx, dy);
        self.tracer.reset_samples_count();
    }

    pub(crate) fn orbit(&mut self, dx: f64, dy: f64) {
        self.camera.orbit(dx, dy);
        self.tracer.reset_samples_count();
    }

    pub(crate) fn dolly(&mut self, amount: f32) {
        self.camera.dolly(amount);
        self.tracer.reset_samples_count();
    }

    pub(crate) fn reset_camera(&mut self) {
        self.camera.reset_camera();
        self.tracer.reset_samples_count();
    }

    pub(crate) fn add_random_sphere(&mut self) {
        self.scene.add_random_sphere(&mut self.rng);
        self.tracer.reset_samples_count();
        self.tracer
            .upload_scene(&self.gpu.device, &self.gpu.queue, &self.scene);
    }

    pub(crate) fn remove_last_sphere(&mut self) {
        self.scene.remove_last_sphere();
        self.tracer.reset_samples_count();
        self.tracer
            .upload_scene(&self.gpu.device, &self.gpu.queue, &self.scene);
    }

    pub(crate) fn increase_exposure(&mut self) {
        self.display.increase_exposure();
        self.display.upload_display_settings(&self.gpu.queue);
    }

    pub(crate) fn decrease_exposure(&mut self) {
        self.display.decrease_exposure();
        self.display.upload_display_settings(&self.gpu.queue);
    }
}
