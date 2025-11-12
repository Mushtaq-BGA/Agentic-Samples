from transformers import AutoModelForCausalLM
# from optimum.intel import OVModelForCausalLM
from transformers import AutoTokenizer, pipeline

model_id = "meta-llama/Llama-3.2-3B"
model = AutoModelForCausalLM.from_pretrained(model_id)
# here the model was already exported so no need to set export=True
# model = OVModelForCausalLM.from_pretrained(model_id)
tokenizer = AutoTokenizer.from_pretrained(model_id)
pipe = pipeline("text-generation", model=model, tokenizer=tokenizer)
results = pipe("He's a dreadful magician and")

print(results)