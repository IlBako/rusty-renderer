use wgpu::{Device, Texture, TextureView};

/// Creates the texture the compute pass writes into and the display pass reads from.
pub(crate) fn create_output_texture(device: &Device, size: (u32, u32)) -> (Texture, TextureView) {
    let texture = device.create_texture(&wgpu::TextureDescriptor {
        usage: wgpu::TextureUsages::STORAGE_BINDING | wgpu::TextureUsages::TEXTURE_BINDING,
        format: wgpu::TextureFormat::Rgba16Float,
        view_formats: &[],
        label: Some("Texture"),
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        size: wgpu::Extent3d {
            width: size.0,
            height: size.1,
            depth_or_array_layers: 1,
        },
    });

    let view = texture.create_view(&wgpu::TextureViewDescriptor::default());

    (texture, view)
}
