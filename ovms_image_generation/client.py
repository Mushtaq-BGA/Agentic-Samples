import gradio as gr
from openai import OpenAI
import base64
from io import BytesIO
from PIL import Image
import os
from datetime import datetime

# Initialize OpenAI client
client = OpenAI(
    base_url="http://localhost:8000/v3",
    api_key="unused"
)

def generate_image(prompt, seed, width, height, steps):
    """Generate image using the OpenVINO FLUX model"""
    try:
        # Ensure output directory exists
        os.makedirs("generated_images", exist_ok=True)
        
        # Generate image
        response = client.images.generate(
            model="OpenVINO/FLUX.1-schnell-int4-ov",
            prompt=prompt,
            extra_body={
                "rng_seed": int(seed),
                "size": f"{width}x{height}",
                "num_inference_steps": int(steps)
            }
        )
        
        # Decode base64 image
        base64_image = response.data[0].b64_json
        image_data = base64.b64decode(base64_image)
        image = Image.open(BytesIO(image_data))
        
        # Save image with timestamp
        timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
        filename = f"generated_images/image_{timestamp}.png"
        image.save(filename)
        
        return image, f"✅ Image generated successfully! Saved as: {filename}"
    
    except Exception as e:
        return None, f"❌ Error generating image: {str(e)}"

# Create Gradio interface
with gr.Blocks(title="🎨 AI Image Generator", theme=gr.themes.Soft()) as demo:
    gr.HTML("""
    <div style="text-align: center; margin-bottom: 10px;">
        <h2>🎨 AI Image Generator</h2>
        <p style="margin: 5px 0;">OpenVINO FLUX.1-schnell model</p>
    </div>
    <style>
        .small-label label {
            font-size: 0.75rem !important;
            font-weight: 500 !important;
            margin-bottom: 4px !important;
        }
    </style>
    """)
    
    with gr.Row():
        with gr.Column(scale=1):
            # Input controls
            prompt_input = gr.Textbox(
                label="✍️ Image Prompt",
                placeholder="Describe the image you want to generate...",
                value="three cute cats sitting on a bench",
                lines=2
            )
            
            with gr.Row():
                seed_input = gr.Number(
                    label="Seed",
                    value=60,
                    precision=0,
                    scale=1
                )
                steps_input = gr.Slider(
                    label="Steps",
                    minimum=1,
                    maximum=20,
                    value=3,
                    step=1,
                    scale=1
                )
                width_input = gr.Dropdown(
                    label="Width",
                    choices=[256, 512, 768, 1024],
                    value=512,
                    scale=1
                )
                height_input = gr.Dropdown(
                    label="Height",
                    choices=[256, 512, 768, 1024],
                    value=512,
                    scale=1
                )
            
            generate_btn = gr.Button(
                "🚀 Generate Image",
                variant="primary",
                size="lg"
            )
            
            # Example prompts - more compact
            with gr.Row():
                example_prompts = [
                    "Sunset landscape",
                    "Futuristic city", 
                    "Robot with balloons",
                    "Astronaut on moon"
                ]
                
                for prompt in example_prompts:
                    gr.Button(
                        prompt,
                        size="sm",
                        scale=1
                    ).click(
                        lambda p=prompt: p,
                        outputs=prompt_input
                    )
            
            status_text = gr.Textbox(
                label="Status",
                interactive=False,
                show_label=False,
                lines=1
            )
        
        with gr.Column(scale=1):
            # Output
            output_image = gr.Image(
                label="🖼️ Generated Image",
                type="pil",
                height=450,
                elem_classes="small-label"
            )
    
    # Connect the generate function
    generate_btn.click(
        fn=generate_image,
        inputs=[prompt_input, seed_input, width_input, height_input, steps_input],
        outputs=[output_image, status_text]
    )
    
    # Allow Enter key to generate
    prompt_input.submit(
        fn=generate_image,
        inputs=[prompt_input, seed_input, width_input, height_input, steps_input],
        outputs=[output_image, status_text]
    )

# Launch the app
if __name__ == "__main__":
    demo.launch(
        share=True,
        inbrowser=True,
        server_name="0.0.0.0",
        server_port=7860
    )
