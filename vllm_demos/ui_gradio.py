import argparse
import gradio as gr
import openai
import asyncio

MODELS = [
    {"name": "Llama-3.1-8B-Instruct", "id": "meta-llama/Llama-3.1-8B-Instruct", "base_url": "http://localhost:8000/v1", "color": "#8e24aa"},
    {"name": "Qwen3-4B", "id": "Qwen/Qwen3-4B", "base_url": "http://localhost:8001/v1", "color": "#039be5"},
    {"name": "Mistral-7B-Instruct-v0.2", "id": "mistralai/Mistral-7B-Instruct-v0.2", "base_url": "http://localhost:8002/v1", "color": "#43a047"},
]

clients = {m["id"]: openai.AsyncOpenAI(api_key="EMPTY", base_url=m["base_url"]) for m in MODELS}

custom_css = """
.gradio-container {background: linear-gradient(135deg, #e3f0ff 0%, #f8e8ff 100%);}
.tab-nav {background: rgba(255,255,255,0.7); border-radius: 18px; margin-bottom: 0.25em; box-shadow: 0 2px 8px rgba(0,0,0,0.08);}
.tab-item {font-size: 1.05em; border-radius: 18px 18px 0 0; margin-right: 4px; padding: 0.3em 1em;}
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
    # Use same logic as client.py for Qwen streaming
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
        # Use Qwen-specific streamer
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
    # Do not use 'return' in async generator

def make_chat_tab(model):
    with gr.Tab(label=model["name"]):
        with gr.Row():
            with gr.Column(scale=3):
                chatbot = gr.Chatbot(height=400)
                # Make textbox occupy most space, send button minimal
                with gr.Row():
                    with gr.Column(scale=10):
                        textbox = gr.Textbox(label="Your message", placeholder="Type your message and press Enter...", lines=2)
                    with gr.Column(scale=1):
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
