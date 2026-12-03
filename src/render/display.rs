use wgpu::{
    BindGroup, BindGroupLayout, Buffer, CommandEncoder, Device, Queue, RenderPipeline,
    TextureFormat, TextureView,
};

use super::{DisplaySettings, gpu_types::GpuDisplaySettings};

pub(crate) struct Display {
    display_settings: DisplaySettings,
    render_pipeline: RenderPipeline,
    render_bind_group: BindGroup,
    display_settings_buffer: Buffer,
    render_bind_group_layout: BindGroupLayout,
}

impl Display {
    pub(crate) fn new(device: &Device, format: TextureFormat, view: &TextureView) -> Self {
        let shader =
            device.create_shader_module(wgpu::include_wgsl!("shaders/display_shader.wgsl"));

        let render_bind_group_layout =
            device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
                label: Some("Render Bind Group Layout"),
                entries: &[
                    // @group(0) @binding(0)
                    // var output_texture: texture_2d<f32>;
                    wgpu::BindGroupLayoutEntry {
                        binding: 0,
                        visibility: wgpu::ShaderStages::FRAGMENT,
                        count: None,
                        ty: wgpu::BindingType::Texture {
                            sample_type: wgpu::TextureSampleType::Float { filterable: false },
                            view_dimension: wgpu::TextureViewDimension::D2,
                            multisampled: false,
                        },
                    },
                    // @group(0) @binding(1)
                    // var<uniform> display_settings: DisplaySettings;
                    wgpu::BindGroupLayoutEntry {
                        binding: 1,
                        visibility: wgpu::ShaderStages::FRAGMENT,
                        count: None,
                        ty: wgpu::BindingType::Buffer {
                            ty: wgpu::BufferBindingType::Uniform,
                            has_dynamic_offset: false,
                            min_binding_size: None,
                        },
                    },
                ],
            });

        let render_pipeline_layout =
            device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
                label: Some("Render Pipeline Layout"),
                bind_group_layouts: &[Some(&render_bind_group_layout)],
                immediate_size: 0,
            });

        let render_pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("Render pipeline"),
            layout: Some(&render_pipeline_layout),
            vertex: wgpu::VertexState {
                module: &shader,
                entry_point: Some("vs_main"),
                buffers: &[],
                compilation_options: wgpu::PipelineCompilationOptions::default(),
            },
            fragment: Some(wgpu::FragmentState {
                module: &shader,
                entry_point: Some("fs_main"),
                targets: &[Some(wgpu::ColorTargetState {
                    format,
                    blend: Some(wgpu::BlendState::REPLACE),
                    write_mask: wgpu::ColorWrites::ALL,
                })],
                compilation_options: wgpu::PipelineCompilationOptions::default(),
            }),
            primitive: wgpu::PrimitiveState {
                topology: wgpu::PrimitiveTopology::TriangleList,
                strip_index_format: None,
                front_face: wgpu::FrontFace::Ccw,
                cull_mode: None,
                unclipped_depth: false,
                conservative: false,
                polygon_mode: wgpu::PolygonMode::Fill,
            },
            depth_stencil: None,
            multisample: wgpu::MultisampleState {
                count: 1,
                mask: !0,
                alpha_to_coverage_enabled: false,
            },
            multiview_mask: None,
            cache: None,
        });

        let display_settings_buffer = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("DisplaySettings Buffer"),
            mapped_at_creation: false,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            size: size_of::<GpuDisplaySettings>() as u64,
        });

        let render_bind_group = Self::build_bind_group(
            device,
            view,
            &display_settings_buffer,
            &render_bind_group_layout,
        );

        let display_settings = DisplaySettings::new(0.0);

        Self {
            display_settings,
            render_pipeline,
            render_bind_group,
            display_settings_buffer,
            render_bind_group_layout,
        }
    }

    pub(crate) fn upload_display_settings(&self, queue: &Queue) {
        let display_settings = GpuDisplaySettings::from(&self.display_settings);
        let display_settings_bytes: &[u8] = bytemuck::bytes_of(&display_settings);
        queue.write_buffer(&self.display_settings_buffer, 0, display_settings_bytes);
    }

    pub(crate) fn increase_exposure(&mut self) {
        let new_exposure = self.display_settings.exposure() + 1.0;
        self.display_settings.change_exposure(new_exposure);
    }

    pub(crate) fn decrease_exposure(&mut self) {
        let new_exposure = self.display_settings.exposure() - 1.0;
        self.display_settings.change_exposure(new_exposure);
    }

    pub(crate) fn create_render_pass(
        &self,
        encoder: &mut CommandEncoder,
        surface_view: &TextureView,
    ) {
        let mut render_pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
            label: Some("Render Pass"),
            color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                view: surface_view,
                resolve_target: None,
                depth_slice: None,
                ops: wgpu::Operations {
                    load: wgpu::LoadOp::Clear(wgpu::Color {
                        r: 1.0,
                        g: 0.0,
                        b: 1.0,
                        a: 1.0,
                    }),
                    store: wgpu::StoreOp::Store,
                },
            })],
            depth_stencil_attachment: None,
            occlusion_query_set: None,
            multiview_mask: None,
            timestamp_writes: None,
        });
        render_pass.set_pipeline(&self.render_pipeline);
        render_pass.set_bind_group(0, &self.render_bind_group, &[]);
        render_pass.draw(0..3, 0..1);
    }

    fn build_bind_group(
        device: &Device,
        view: &TextureView,
        display_settings_buffer: &Buffer,
        bind_group_layout: &BindGroupLayout,
    ) -> BindGroup {
        device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("Render Bind Group"),
            layout: bind_group_layout,
            entries: &[
                wgpu::BindGroupEntry {
                    binding: 0,
                    resource: wgpu::BindingResource::TextureView(view),
                },
                wgpu::BindGroupEntry {
                    binding: 1,
                    resource: display_settings_buffer.as_entire_binding(),
                },
            ],
        })
    }

    pub(crate) fn rebuild_bind_group(&mut self, device: &Device, view: &TextureView) {
        self.render_bind_group = Self::build_bind_group(
            device,
            view,
            &self.display_settings_buffer,
            &self.render_bind_group_layout,
        );
    }
}
