#!/usr/bin/env python3

import gradio as gr

def simple_response(query):
    return f"You asked: {query}"

if __name__ == "__main__":
    print("🚀 Testing Gradio UI...")
    
    interface = gr.Interface(
        fn=simple_response,
        inputs=gr.Textbox(label="Enter your query", lines=2),
        outputs=gr.Textbox(label="Response"),
        title="🤖 Test UI",
        description="Simple test interface"
    )
    
    print("📍 Launching interface...")
    interface.launch(
        server_name="127.0.0.1", 
        server_port=7860, 
        share=False, 
        inbrowser=False
    )
