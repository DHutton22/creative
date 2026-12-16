export interface ImageDimensions {
  width: number;
  height: number;
}

export function fitImageWithinBounds(
  width: number,
  height: number,
  maxDimension = 1920,
): ImageDimensions {
  if (!Number.isFinite(width) || !Number.isFinite(height) || !Number.isFinite(maxDimension) ||
      width <= 0 || height <= 0 || maxDimension <= 0) {
    throw new Error("Image dimensions must be positive numbers.");
  }

  const scale = Math.min(1, maxDimension / Math.max(width, height));
  return {
    width: Math.max(1, Math.round(width * scale)),
    height: Math.max(1, Math.round(height * scale)),
  };
}

export async function compressPhoto(
  image: Blob,
  maxSizeBytes: number,
  onProgress: (progress: number) => void = () => {},
): Promise<Blob> {
  if (!image.type.startsWith("image/")) {
    throw new Error("Please choose an image file.");
  }
  if (image.size > 50 * 1024 * 1024) {
    throw new Error("Photos must be smaller than 50MB before compression.");
  }
  if (!Number.isFinite(maxSizeBytes) || maxSizeBytes <= 0) {
    throw new Error("Maximum photo size must be a positive number.");
  }

  onProgress(0);
  const bitmap = await createImageBitmap(image);
  try {
    const initial = fitImageWithinBounds(bitmap.width, bitmap.height);
    const qualities = [0.84, 0.74, 0.64, 0.54];
    let dimensions = initial;

    for (let attempt = 0; attempt < 8; attempt++) {
      const canvas = document.createElement("canvas");
      canvas.width = dimensions.width;
      canvas.height = dimensions.height;
      const context = canvas.getContext("2d");
      if (!context) throw new Error("This browser cannot process photos.");

      context.fillStyle = "#fff";
      context.fillRect(0, 0, canvas.width, canvas.height);
      context.drawImage(bitmap, 0, 0, canvas.width, canvas.height);

      const quality = qualities[Math.min(attempt, qualities.length - 1)];
      const compressed = await new Promise<Blob>((resolve, reject) => {
        canvas.toBlob(
          (blob) => blob ? resolve(blob) : reject(new Error("Photo compression failed.")),
          "image/jpeg",
          quality,
        );
      });

      onProgress(Math.min(95, Math.round(((attempt + 1) / 8) * 95)));
      if (compressed.size <= maxSizeBytes) {
        onProgress(100);
        return compressed;
      }

      dimensions = {
        width: Math.max(1, Math.floor(dimensions.width * 0.82)),
        height: Math.max(1, Math.floor(dimensions.height * 0.82)),
      };
    }

    throw new Error(`Compressed photo is still larger than ${(maxSizeBytes / (1024 * 1024)).toFixed(1)}MB.`);
  } finally {
    bitmap.close();
  }
}

interface UploadPhotoOptions {
  baseUrl: string;
  apiKey: string;
  accessToken: string;
  bucket: string;
  path: string;
  image: Blob;
  onProgress: (progress: number | null) => void;
}

export function uploadPhotoWithProgress({
  baseUrl,
  apiKey,
  accessToken,
  bucket,
  path,
  image,
  onProgress,
}: UploadPhotoOptions): Promise<void> {
  return new Promise((resolve, reject) => {
    const request = new XMLHttpRequest();
    const encodedPath = path.split("/").map(encodeURIComponent).join("/");
    const endpoint = `${baseUrl.replace(/\/$/, "")}/storage/v1/object/${encodeURIComponent(bucket)}/${encodedPath}`;

    request.open("POST", endpoint);
    request.setRequestHeader("apikey", apiKey);
    request.setRequestHeader("Authorization", `Bearer ${accessToken}`);
    request.setRequestHeader("cache-control", "3600");
    request.setRequestHeader("content-type", image.type || "image/jpeg");
    request.setRequestHeader("x-upsert", "false");

    request.upload.onprogress = (event) => {
      onProgress(event.lengthComputable && event.total > 0
        ? Math.round((event.loaded / event.total) * 100)
        : null);
    };
    request.onload = () => {
      if (request.status >= 200 && request.status < 300) {
        resolve();
        return;
      }

      let message = `Photo upload failed (${request.status}).`;
      try {
        const response = JSON.parse(request.responseText) as { message?: string; error?: string };
        message = response.message || response.error || message;
      } catch {
        // Keep the HTTP status message when the storage service returns non-JSON.
      }
      reject(new Error(message));
    };
    request.onerror = () => reject(new Error("Network error while uploading photo."));
    request.onabort = () => reject(new Error("Photo upload was cancelled."));
    request.send(image);
  });
}
