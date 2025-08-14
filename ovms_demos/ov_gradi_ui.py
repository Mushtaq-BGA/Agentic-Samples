import argparse
import gradio as gr
import openai
import asyncio
import base64
from io import BytesIO
from PIL import Image

MODELS = [
    {"name": "Llama-3.1-8B-Instruct", "id": "meta-llama/Llama-3.1-8B-Instruct", "base_url": "http://localhost:8000/v1", "color": "#8e24aa"},
    {"name": "Qwen3-4B", "id": "Qwen/Qwen3-4B", "base_url": "http://localhost:8001/v1", "color": "#039be5"},
    {"name": "Mistral-7B-Instruct-v0.2", "id": "mistralai/Mistral-7B-Instruct-v0.2", "base_url": "http://localhost:8002/v1", "color": "#43a047"},
    {"name": "FLUX.1-schnell-int4-ov (ImageGen)", "id": "OpenVINO/FLUX.1-schnell-int4-ov", "base_url": "http://localhost:8003/v1", "color": "#ff9800", "type": "imagegen"},
]

clients = {m["id"]: openai.AsyncOpenAI(api_key="EMPTY", base_url=m["base_url"]) for m in MODELS if m.get("type") != "imagegen"}

custom_css = """
.gradio-container {background: linear-gradient(135deg, #e3f0ff 0%, #f8e8ff 100%);}
.tab-nav {background: transparent; border-radius: 32px; margin-bottom: 0.25em; box-shadow: none; border: none; display: flex; justify-content: flex-start; gap: 0.5em;}
.tab-item {font-size: 1.08em; border-radius: 32px !important; margin-right: 0.5em; padding: 0.5em 2em; border: none; background: #fff; color: #333; font-weight: 600; box-shadow: 0 2px 8px rgba(33,33,33,0.10); transition: background 0.2s, color 0.2s;}
.tab-item[data-index="0"] {background: linear-gradient(90deg, #8e24aa 60%, #ce93d8 100%); color: #fff;}
.tab-item[data-index="1"] {background: linear-gradient(90deg, #039be5 60%, #81d4fa 100%); color: #fff;}
.tab-item[data-index="2"] {background: linear-gradient(90deg, #43a047 60%, #a5d6a7 100%); color: #fff;}
.tab-item.selected {box-shadow: 0 4px 16px rgba(33,33,33,0.16); border: 2px solid #fff;}
.model-header {font-size: 1.15em; font-weight: bold; margin-bottom: 0.2em; text-shadow: 0 1px 4px #fff; color: #8e24aa;}
.model-id {font-size: 0.95em; color: #666; margin-bottom: 0.2em;}
.gr-chatbot {border-radius: 32px !important; background: rgba(255,255,255,0.55) !important; box-shadow: 0 4px 24px rgba(33,33,33,0.08) !important; backdrop-filter: blur(8px) !important; margin-bottom: 0.2em !important;}
.gr-chat-message.user, .gr-chat-message.assistant {border-radius: 24px !important; background: rgba(255,255,255,0.7) !important; box-shadow: 0 2px 8px rgba(0,0,0,0.08) !important; margin-bottom: 0.15em !important;}
input, textarea {font-family: 'Segoe UI', 'Inter', Arial, sans-serif !important; font-size: 1.08em !important; background: rgba(255,255,255,0.85) !important; border-radius: 18px !important; box-shadow: 0 1px 8px rgba(0,0,0,0.08) !important; backdrop-filter: blur(4px) !important; margin-bottom: 0.1em !important;}
.gr-button {background: linear-gradient(90deg, #8e24aa 0%, #039be5 100%); color: #fff; border-radius: 18px; font-weight: 300; box-shadow: 0 2px 8px rgba(0,0,0,0.08); font-size: 0.75em; padding: 0.08em 0.3em; min-width: 18px; width: 32px; height: 28px; margin-left: 0.2em !important;}
.gr-row, .gr-column {gap: 0.2em !important;}
"""

grad_theme = gr.themes.Soft(
    primary_hue="purple",
    secondary_hue="blue",
    neutral_hue="gray",
    font="Inter",
    spacing_size="lg",
    radius_size="lg",
    text_size="lg",
)

async def qwen_streamer(message, history, chatbot):
    client = clients["Qwen/Qwen3-4B"]
    messages = [
        {"role": "system", "content": "You are a helpful assistant."},
        {"role": "user", "content": message},
    ]
    stream = await client.chat.completions.create(
        model="Qwen/Qwen3-4B",
        messages=messages,
        stream=True,
        max_tokens=256,
        extra_body={"chat_template_kwargs": {"enable_thinking": False}}
    )
    full_response = ""
    async for chunk in stream:
        delta = chunk.choices[0].delta
        if delta and delta.content:
            full_response += delta.content
            chatbot[-1] = (message, full_response)
            yield chatbot

async def stream_response(message, history, model_id, chatbot):
    if model_id == "Qwen/Qwen3-4B":
        async for update in qwen_streamer(message, history, chatbot):
            yield update
        return
    client = clients[model_id]
    messages = []
    if history:
        for user_msg, bot_msg in history:
            messages.append({"role": "user", "content": user_msg})
            messages.append({"role": "assistant", "content": bot_msg})
    messages.append({"role": "user", "content": message})
    stream = await client.chat.completions.create(
        model=model_id,
        messages=messages,
        stream=True,
        max_tokens=256
    )
    full_response = ""
    async for chunk in stream:
        delta = chunk.choices[0].delta
        if delta and delta.content:
            full_response += delta.content
            chatbot[-1] = (message, full_response)
            yield chatbot

def make_chat_tab(model):
    with gr.Tab(label=model["name"]):
        with gr.Row():
            with gr.Column(scale=3):
                if model.get("type") == "imagegen":
                    image_output = gr.Image(label="Generated Image")
                    prompt_box = gr.Textbox(label="Image Prompt", placeholder="Describe the image you want to generate...", lines=2)
                    gen_btn = gr.Button("Generate", variant="primary")
                    image_client = openai.OpenAI(base_url="http://localhost:8010/v3", api_key="unused")
                    def generate_image(prompt):
                        try:
                            response = image_client.images.generate(
                                model="OpenVINO/FLUX.1-schnell-int4-ov",
                                prompt=prompt,
                                extra_body={
                                    "rng_seed": 42,
                                    "size": "512x512",
                                    "num_inference_steps": 2
                                }
                            )
                            base64_image = response.data[0].b64_json
                            image_data = base64.b64decode(base64_image)
                            image = Image.open(BytesIO(image_data))
                            return image
                        except Exception as e:
                            return None
                    gen_btn.click(generate_image, [prompt_box], [image_output])
                else:
                    chatbot = gr.Chatbot(height=400)
                    with gr.Row():
                        textbox = gr.Textbox(label="Your message", placeholder="Type your message and press Enter...", lines=2)
                        send_btn = gr.Button("Send", variant="primary")
                    state = gr.State([])
                    def sync_stream_response(message, history):
                        history = history or []
                        chatbot_history = history + [(message, "")]
                        # Show user message immediately
                        yield chatbot_history, chatbot_history
                        loop = asyncio.new_event_loop()
                        asyncio.set_event_loop(loop)
                        async_gen = stream_response(message, history, model["id"], chatbot_history)
                        try:
                            while True:
                                updated_chatbot = loop.run_until_complete(async_gen.__anext__())
                                yield updated_chatbot, chatbot_history
                        except StopAsyncIteration:
                            pass
                        finally:
                            loop.close()
                    textbox.submit(sync_stream_response, [textbox, state], [chatbot, state])
                    send_btn.click(sync_stream_response, [textbox, state], [chatbot, state])
            with gr.Column(scale=1):
                gr.HTML(f'<div class="model-header">{model["name"]} Chatbot</div>')
                gr.HTML(f'<div class="model-id">Model ID: {model["id"]}<br>Endpoint: {model["base_url"]}</div>')

with gr.Blocks(css=custom_css, theme=grad_theme) as demo:
    for m in MODELS:
        make_chat_tab(m)

demo.launch(server_name="0.0.0.0", server_port=7860)
