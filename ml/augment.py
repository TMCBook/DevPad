"""Light random distortions, so the model sees more variety than the training lines contain."""
import math
import random

from PIL import Image, ImageEnhance, ImageFilter

WHITE = (255, 255, 255)


def augment(image: Image.Image, rng: random.Random = random) -> Image.Image:
    """Each distortion is applied some of the time and kept small enough that the text stays readable."""
    if rng.random() < 0.5:      # slant (shear): handwriting leans differently per person
        shear = rng.uniform(-0.25, 0.25)
        w, h = image.size
        extra = int(math.ceil(abs(shear) * h))
        offset = -extra if shear > 0 else 0
        image = image.transform((w + extra, h), Image.Transform.AFFINE, (1, shear, offset, 0, 1, 0),
                                resample=Image.Resampling.BILINEAR, fillcolor=WHITE)
    if rng.random() < 0.5:
        image = image.rotate(rng.uniform(-2.0, 2.0), resample=Image.Resampling.BILINEAR, expand=True, fillcolor=WHITE)
    if rng.random() < 0.3:      # thicker (min filter) or thinner (max filter) ink
        image = image.filter(ImageFilter.MinFilter(3) if rng.random() < 0.7 else ImageFilter.MaxFilter(3))
    if rng.random() < 0.2:
        image = image.filter(ImageFilter.GaussianBlur(rng.uniform(0.3, 1.0)))
    if rng.random() < 0.3:
        image = ImageEnhance.Contrast(image).enhance(rng.uniform(0.6, 1.2))
    return image
