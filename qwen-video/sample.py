from threading import Thread

from transformers import (
    AutoProcessor,
    Qwen3VLForConditionalGeneration,
    TextIteratorStreamer,
)

# default: Load the model on the available device(s)
model = Qwen3VLForConditionalGeneration.from_pretrained(
    "Qwen/Qwen3-VL-2B-Instruct", dtype="auto", device_map="auto"
)

# We recommend enabling flash_attention_2 for better acceleration and memory saving, especially in multi-image and video scenarios.
# model = Qwen3VLForConditionalGeneration.from_pretrained(
#     "Qwen/Qwen3-VL-2B-Instruct",
#     dtype=torch.bfloat16,
#     attn_implementation="flash_attention_2",
#     device_map="auto",
# )

processor = AutoProcessor.from_pretrained("Qwen/Qwen3-VL-2B-Instruct")

messages = [
    {
        "role": "user",
        "content": [
            {
                "type": "image",
                "image": "https://qianwen-res.oss-cn-beijing.aliyuncs.com/Qwen-VL/assets/demo.jpeg",
            },
            {"type": "text", "text": "Describe this image."},
        ],
    }
]

# Preparation for inference
inputs = processor.apply_chat_template(
    messages,
    tokenize=True,
    add_generation_prompt=True,
    return_dict=True,
    return_tensors="pt"
)
inputs = {key: value.to(model.device) for key, value in inputs.items()}

# Stream tokens as they are generated to avoid waiting for full completion.
streamer = TextIteratorStreamer(
    processor.tokenizer, skip_prompt=True, skip_special_tokens=True
)

generation_kwargs = {**inputs, "max_new_tokens": 128, "streamer": streamer}

worker = Thread(target=model.generate, kwargs=generation_kwargs)
worker.start()

output_buffer = []
print("Assistant:", end=" ", flush=True)
for token_text in streamer:
    print(token_text, end="", flush=True)
    output_buffer.append(token_text)

worker.join()
print("\n")
