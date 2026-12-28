# Sistem Tempahan Bufet Ramadan 2027, Restoran Tuuu…. Dia Pak Tam

| Fail | Kegunaan |
| --- | --- |
| `public/index.html` | Keseluruhan sistem (paparan pelanggan dan admin) |
| `public/config.js` | Alamat dan kunci awam Supabase |
| `public/sw.js` | Menerima noti desktop semasa panel admin ditutup |
| `public/_headers`, `public/_redirects` | Tetapan Cloudflare Pages |
| `supabase/schema.sql` | Pangkalan data: jadual, had pax, log masuk |

Nama menu di Supabase, GitHub dan Cloudflare mungkin berubah sedikit dari semasa ke semasa.

Ekstrak fail zip dahulu, kemudian ikut urutan **Supabase, GitHub, Cloudflare**. `config.js` mesti diisi sebelum fail dimuat naik ke GitHub.

## 1. Supabase (pangkalan data)

1. Cipta projek baharu di supabase.com. Pilih region **Singapore** kerana paling dekat.
2. Buka **SQL Editor**, tampal seluruh isi `supabase/schema.sql`, kemudian tekan **Run**.
3. Masih di SQL Editor, cipta akaun pemilik. Tukar ID, nama dan PIN 6 digit kepada pilihan anda:

   ```sql
   select app.cipta_pemilik('IDANDA', 'Nama Anda', 'PIN6DIGIT');
   ```

   Arahan yang sama digunakan untuk menetapkan semula PIN pemilik jika terlupa. Padam arahan itu daripada SQL Editor selepas dijalankan.
4. Salin **Project URL** (`https://xxxx.supabase.co`) dan kunci **publishable** (atau **anon**) daripada **Project Settings**.
5. Tampal kedua-duanya dalam `public/config.js`:

   ```js
   window.PAKTAM_DB = {
     url: 'https://xxxx.supabase.co',
     key: 'sb_publishable_xxxx'
   };
   ```

**Jangan** gunakan kunci `secret` atau `service_role`. Kunci itu membuka semua data, dan `config.js` boleh dibaca oleh sesiapa.

## 2. GitHub

Cipta repositori **Private**, kemudian muat naik isi folder ini. `README.md`, `public` dan `supabase` mesti berada di aras paling atas repositori.

- Tanpa Git: di halaman repositori, pilih **Add file > Upload files**, kemudian seret `README.md`, folder `public` dan folder `supabase`. Jangan muat naik fail zip itu sendiri. Fail `.gitignore` tidak wajib untuk cara ini.
- Dengan Git:

  ```
  git init
  git add .
  git commit -m "Sistem tempahan bufet Pak Tam"
  git branch -M main
  git remote add origin https://github.com/NAMA/REPO.git
  git push -u origin main
  ```

## 3. Cloudflare Pages

1. **Workers & Pages > Create > Pages > Connect to Git**, kemudian pilih repositori tadi.
2. Framework preset: **None**. Build command: **kosongkan**. Build output directory: **`public`**.
3. Tekan **Save and Deploy**. Selepas ini, setiap perubahan di GitHub diterbitkan secara automatik.

| Pautan | Untuk |
| --- | --- |
| `https://projek-anda.pages.dev` | Pelanggan |
| `https://projek-anda.pages.dev/admin` | Pemilik dan staf |

## 4. Semakan sebelum dibuka kepada pelanggan

- [ ] Log masuk di `/admin`, buka **Tetapan**, dan sahkan tarikh operasi, galeri, harga, no. akaun, QR dan terma. Tetapan yang diubah semasa mod ujian tidak dibawa bersama, jadi isi semula di sini.
- [ ] Jika harga awal sudah bermula, tekan **Aktif / Bermula** pada pakej Tempahan Awal dan semak harga pada poster.
- [ ] Buat satu tempahan ujian dari telefon lain bersama resit. Pastikan loceng admin menerimanya dan resit boleh dibuka.
- [ ] Tambah pax pada tempahan itu, kemudian tukar statusnya kepada Batal supaya kekosongan dilepaskan.
- [ ] Cetak atau simpan satu invois sebagai PDF.

## Pengguna

- Staf menekan **Daftar pengguna** di halaman log masuk, dan pemilik meluluskannya di tab **Pengguna**. Pemilik juga boleh mendaftarkan staf terus di tab itu.
- **Pemilik**: semua fungsi. **Staf**: semua kecuali Pengguna. Di Tetapan, staf hanya melihat bahagian bunyi dan noti.
- **Tambah Rekod** di tab Rekod Tempahan boleh digunakan oleh pemilik dan staf. Tekan **FOC semua pax** untuk jemputan yang tidak perlu membayar: jumlahnya RM 0 dan tidak dikira sebagai jualan, tetapi pax tetap dikira dalam had harian.
- PIN salah berulang kali akan mengunci ID selama 15 minit.
- Hanya pemilik boleh memadam tempahan. Rekod yang dipadam tidak boleh dikembalikan; gunakan status **Batal** jika rekod perlu disimpan.
- Setiap pengguna mempunyai status notifikasi sendiri. Menandakan dibaca atau mengosongkan senarai tidak menjejaskan pengguna lain. Ikon perubahan pada tempahan kekal.

## Bunyi dan noti desktop

- **Bunyi noti** berfungsi semasa panel admin terbuka, termasuk di tab belakang. Selepas halaman dimuat semula, tekan sekali di mana-mana pada skrin kerana pelayar menyekat bunyi sebelum itu.
- **Noti desktop** berfungsi walaupun panel admin ditutup. Pada setiap komputer: log masuk, buka **Tetapan**, tekan **Hidupkan** pada Noti desktop, benarkan, kemudian tekan **Uji**.
- Chrome atau Edge mesti masih berjalan di latar belakang. Di Chrome: **Settings > System > Continue running background apps when Google Chrome is closed**. Tetapan yang serupa ada di Edge. Jika komputer dimatikan, noti sampai apabila pelayar dibuka semula (dalam 24 jam).
- Jika Uji menyatakan pg_net belum aktif, buka Supabase > **Database > Extensions** dan aktifkan `pg_net`, kemudian jalankan semula `schema.sql`.

## Penjagaan

- Apabila `supabase/schema.sql` berubah, jalankan semula seluruh fail itu di SQL Editor **sebelum** memuat naik `index.html` yang baharu. Tempahan sedia ada tidak dipadam. Jangan ganti `public/config.js` yang sudah diisi.
- Projek percuma Supabase dijeda jika tidak digunakan kira-kira seminggu. Buka papan pemuka Supabase untuk mengaktifkannya semula, atau gunakan pelan berbayar sepanjang musim tempahan.
- Muat turun sandaran JSON di **Tetapan** secara berkala. Sandaran ini tidak mengandungi gambar resit, dan mengandungi data peribadi pelanggan, jadi simpan di tempat selamat.
- Selagi `config.js` kosong, sistem berada dalam mod ujian: data hanya pada peranti itu, dengan ID `ADMIN01` dan PIN `1234`. Data contoh dan akaun ini tidak wujud dalam mod dalam talian.
