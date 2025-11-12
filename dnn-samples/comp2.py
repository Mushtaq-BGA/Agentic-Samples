import time
import torch
from transformers import AutoModelForCausalLM, AutoTokenizer
import openvino_genai

# ---------------------------------------------------------
# Configuration
# ---------------------------------------------------------
model_id = "meta-llama/Llama-3.2-3B"
prompt = "He's a dreadful magician and"
max_new_tokens = 50
device_ov = "CPU"  # or "GPU"

# ---------------------------------------------------------
# PyTorch Inference (accurate TTFT)
# ---------------------------------------------------------
print("=== PyTorch Inference ===")

tokenizer = AutoTokenizer.from_pretrained(model_id)
model_torch = AutoModelForCausalLM.from_pretrained(model_id, torch_dtype=torch.float32, device_map="auto")
model_torch.eval()

inputs = tokenizer(prompt, return_tensors="pt").to(model_torch.device)

# Warmup (avoid cold start)
_ = model_torch.generate(**inputs, max_new_tokens=1)

# Manual streaming-like loop for TTFT measurement
start_time = time.time()
first_token_time = None

with torch.no_grad():
    past_key_values = None
    generated = inputs["input_ids"]

    for step in range(max_new_tokens):
        outputs = model_torch(input_ids=generated, past_key_values=past_key_values, use_cache=True)
        logits = outputs.logits[:, -1, :]
        past_key_values = outputs.past_key_values

        next_token = torch.argmax(logits, dim=-1, keepdim=True)
        generated = torch.cat([generated, next_token], dim=-1)

        # Mark first token
        if first_token_time is None:
            first_token_time = time.time() - start_time
            print(f"\n[first token at {first_token_time:.3f}s] ", end="")

        # Print token as it arrives
        print(tokenizer.decode(next_token[0], skip_special_tokens=True), end="", flush=True)

total_time_torch = time.time() - start_time

print(f"\n🕐 PyTorch TTFT:  {first_token_time:.3f} s")
print(f"⏱️ PyTorch total: {total_time_torch:.3f} s\n")

# ---------------------------------------------------------
# OpenVINO Inference
# ---------------------------------------------------------
print("=== OpenVINO Inference ===")
ov_model = "./Llama-3.2-3B_ov"  # path to the OpenVINO model directory
pipe = openvino_genai.LLMPipeline(ov_model, device=device_ov)
config = openvino_genai.GenerationConfig()
config.max_new_tokens = max_new_tokens

# Warmup
_ = pipe.generate("Hello", config, streamer=lambda x: openvino_genai.StreamingStatus.RUNNING)

first_token_time_ov = [None]

def streamer(subword):
    if first_token_time_ov[0] is None:
        first_token_time_ov[0] = time.time() - start_time
        print(f"\n[first token at {first_token_time_ov[0]:.3f}s] ", end="")
    print(subword, end="", flush=True)
    return openvino_genai.StreamingStatus.RUNNING

start_time = time.time()
pipe.generate(prompt, config, streamer)
total_time_ov = time.time() - start_time

print(f"\n🕐 OpenVINO TTFT:  {first_token_time_ov[0]:.3f} s")
print(f"⏱️ OpenVINO total: {total_time_ov:.3f} s\n")

# ---------------------------------------------------------
# Summary
# ---------------------------------------------------------
print("=== Summary ===")
print(f"PyTorch TTFT:  {first_token_time:.3f} s")
print(f"PyTorch Total: {total_time_torch:.3f} s")
print(f"OpenVINO TTFT: {first_token_time_ov[0]:.3f} s")
print(f"OpenVINO Total:{total_time_ov:.3f} s")
