-- ============================================================================
-- Al-Refaey Motorcycles Platform — Migration 004: Official Reference Seed
-- Contains ONLY Egyptian governorates, base categories & official showroom info.
-- ZERO fake users, ZERO fake passwords, ZERO fake listings, ZERO fake prices.
-- ============================================================================

insert into public.governorates (name_ar, slug) values
  ('دمياط', 'damietta'),
  ('الدقهلية', 'dakahlia'),
  ('بورسعيد', 'port-said'),
  ('الإسماعيلية', 'ismailia'),
  ('السويس', 'suez'),
  ('الشرقية', 'sharqia'),
  ('القليوبية', 'qalyubia'),
  ('القاهرة', 'cairo'),
  ('الجيزة', 'giza'),
  ('الإسكندرية', 'alexandria'),
  ('البحيرة', 'beheira'),
  ('الغربية', 'gharbia'),
  ('المنوفية', 'monufia'),
  ('كفر الشيخ', 'kafr-el-sheikh'),
  ('مطروح', 'matrouh'),
  ('شمال سيناء', 'north-sinai'),
  ('جنوب سيناء', 'south-sinai'),
  ('البحر الأحمر', 'red-sea'),
  ('الفيوم', 'fayoum'),
  ('بني سويف', 'beni-suef'),
  ('المنيا', 'minya'),
  ('أسيوط', 'assiut'),
  ('سوهاج', 'sohag'),
  ('قنا', 'qena'),
  ('الأقصر', 'luxor'),
  ('أسوان', 'aswan'),
  ('الوادي الجديد', 'new-valley')
on conflict (slug) do nothing;

insert into public.categories (name_ar, slug, sort_order) values
  ('جديد', 'new', 1),
  ('كسر زيرو', 'kasr-zero', 2),
  ('مستعمل', 'used', 3),
  ('إكسسوارات ومستلزمات', 'accessories', 4)
on conflict (slug) do nothing;

insert into public.site_settings (key, value) values
  ('brand', '{
    "trade_name": "معرض ال رفاعي لتجارة الموتوسيكلات",
    "owner_name": "إسلام الرفاعي",
    "address": "محافظة دمياط – مركز كفر البطيخ – المحطة الجديدة – أول نزلة الكوبري العلوي",
    "phones": ["01201286473", "01555674108", "01010864108"],
    "whatsapp_primary": "201010864108",
    "maps_url": "https://maps.google.com/?q=31.405615,31.738256",
    "latitude": 31.405615,
    "longitude": 31.738256,
    "hashtag": "#ال_رفاعي_لتجاره_الموتسيكلات",
    "maintenance_notice": "المعرض متخصص في التجارة والبيع والشراء فقط — لا توجد خدمة صيانة موتوسيكلات.",
    "theme": { "background": "#09090b", "surface": "#121216", "primary": "#d4af37", "text": "#f8fafc" }
  }'::jsonb),
  ('social_links', '{
    "facebook": "https://www.facebook.com/110129174766962",
    "youtube": "https://youtube.com/@eslam_saber-elrefaey",
    "tiktok": "https://www.tiktok.com/@eslamelrefaey2",
    "instagram": "https://www.instagram.com/eslam.elrefey",
    "whatsapp_channel": "https://whatsapp.com/channel/0029Vb3CR5GFi8xisfFpWF2E",
    "telegram": "https://t.me/EslamElrefaey99",
    "x": "https://x.com/eslam0101086411"
  }'::jsonb),
  ('warranty_policy', '[
    "شهادة ضمان لمدة سنة كاملة موقعة ومختومة لأي موتوسيكل يغادر معرض ال رفاعي، سواء كان جديداً أو مستعملاً، وفق شروط الضمان المعتمدة.",
    "الموتوسيكل المستعمل له ضمان 10 أيام، مع رد كامل المبلغ في حالة وجود مشكلة مشمولة بالضمان وفق الشروط.",
    "ضمان الاستبدال في أي وقت وفق الشروط المتفق عليها."
  ]'::jsonb)
on conflict (key) do nothing;
