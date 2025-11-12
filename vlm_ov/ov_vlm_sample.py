import numpy as np
import openvino as ov
import openvino_genai
from PIL import Image

# Choose GPU instead of CPU in the line below to run the model on Intel integrated or discrete GPU
pipe = openvino_genai.VLMPipeline("./InternVL3-1B_ov", "CPU")

image = Image.open("shopfloor.jpg")
image_data = np.array(image)
image_data = ov.Tensor(image_data)

prompt = "Can you describe the image?"
result = pipe.generate(prompt, image=image_data, max_new_tokens=100)

# To input multiple images, use 'images='
# result = pipe.generate(prompt, images=[image_data], max_new_tokens=100)

# To input videos frames, use 'videos=', frames_data layout = [Frame num, H, W, C]
# result = pipe.generate(prompt, videos=[frames_data], max_new_tokens=100)

print(result.texts[0])