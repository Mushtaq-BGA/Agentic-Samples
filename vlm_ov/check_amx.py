import os
import torch
from transformers import AutoModelForCausalLM, AutoTokenizer

os.environ["DNNL_VERBOSE"] = "1"

model_name = "bert-base-uncased"
tokenizer = AutoTokenizer.from_pretrained(model_name)
model = AutoModelForCausalLM.from_pretrained(model_name).to("cpu")

inputs = tokenizer("Hello world", return_tensors="pt")

with torch.no_grad():
    outputs = model(**inputs)

print("Done.")
