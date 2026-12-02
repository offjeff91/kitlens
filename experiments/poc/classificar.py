import sys
from PIL import Image
from transformers import ViTImageProcessor, ViTForImageClassification
import torch

caminho = sys.argv[1]

processor = ViTImageProcessor.from_pretrained("google/vit-base-patch16-224")
model = ViTForImageClassification.from_pretrained("google/vit-base-patch16-224")

imagem = Image.open(caminho).convert("RGB")
inputs = processor(images=imagem, return_tensors="pt")

with torch.no_grad():
    logits = model(**inputs).logits

probs = logits.softmax(dim=-1)[0]
top5 = probs.topk(5)
for p, idx in zip(top5.values, top5.indices):
    print(f"{model.config.id2label[idx.item()]}: {p.item():.1%}")
