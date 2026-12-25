// Phase 2 Storage Image Test Helper (compresses client-side to protect Supabase 1GB free tier)

window.ElrefaeyStorage = (function () {
  const BUCKET = "listing-media";

  function compressImage(file, maxWidth = 1280, quality = 0.8) {
    return new Promise((resolve, reject) => {
      const reader = new FileReader();
      reader.onerror = () => reject(new Error("فشل قراءة الصورة."));
      reader.onload = () => {
        const img = new Image();
        img.onerror = () => reject(new Error("ملف الصورة غير صالح."));
        img.onload = () => {
          const scale = Math.min(1, maxWidth / img.width);
          const canvas = document.createElement("canvas");
          canvas.width = Math.round(img.width * scale);
          canvas.height = Math.round(img.height * scale);
          canvas.getContext("2d").drawImage(img, 0, 0, canvas.width, canvas.height);
          canvas.toBlob(
            blob => blob ? resolve(blob) : reject(new Error("فشل ضغط الصورة.")),
            "image/webp",
            quality
          );
        };
        img.src = reader.result;
      };
      reader.readAsDataURL(file);
    });
  }

  async function uploadTestImage(client, userId, file) {
    if (!userId) return { error: { message: "سجّل الدخول أولاً." } };
    const blob = await compressImage(file, 1280, 0.8);
    if (blob.size > 5 * 1024 * 1024) {
      return { error: { message: "حجم الصورة بعد الضغط يتجاوز 5 ميجابايت." } };
    }
    const path = `${userId}/phase2-test-${Date.now()}.webp`;
    const up = await client.storage.from(BUCKET).upload(path, blob, {
      contentType: "image/webp",
      upsert: false
    });
    if (up.error) return { error: up.error };
    const { data: pub } = client.storage.from(BUCKET).getPublicUrl(path);
    return { path, publicUrl: pub.publicUrl, sizeKb: Math.round(blob.size / 1024), error: null };
  }

  async function listMyImages(client, userId) {
    return client.storage.from(BUCKET).list(userId, { limit: 30, sortBy: { column: "created_at", order: "desc" } });
  }

  async function deleteImage(client, path) {
    return client.storage.from(BUCKET).remove([path]);
  }

  return { compressImage, uploadTestImage, listMyImages, deleteImage };
})();
