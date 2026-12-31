# win-pc-specs

Script PowerShell thu thap day du cau hinh phan cung & he thong Windows truc tiep tu he dieu hanh - **khong can vao BIOS/CMOS** va khong dung `wmic` (tuong thich Windows 10 va Windows 11, ke ca ban 24H2+).

## Tinh nang

- **He thong & Windows**: Hostname, User, Domain/Workgroup, hang/dong may, loai may (Desktop/Laptop), ban Windows, phien ban/Build, ngay cai dat, uptime, trang thai ban quyen (chi doc trang thai, **khong** trich xuat product key).
- **Mainboard & BIOS/UEFI**: Hang, model, version, serial mainboard; phien ban/ngay phat hanh BIOS, SMBIOS, Service Tag/Serial may, che do boot (`UEFI` / `Legacy BIOS`), `Secure Boot`, `TPM`.
- **CPU**: Ten, socket, so nhan/luong, xung nhip, cache L2/L3, trang thai ao hoa `VT-x`/`AMD-V` (xu ly dung truong hop Hypervisor dang bat), `SLAT`.
- **RAM**: Tong dung luong lap dat/kha dung/dang trong, so khe dang dung / tong khe, dung luong toi da mainboard ho tro, chi tiet tung thanh (DDR3/4/5, DIMM/SODIMM, dung luong, bus, hang, ma part, serial).
- **GPU**: Ten, VRAM doc uu tien tu Registry (`HardwareInformation.qwMemorySize`) de tranh gioi han 4 GB cua WMI `AdapterRAM`, driver/ngay driver, do phan giai & tan so quet.
- **O cung & phan vung**: Model, dung luong, loai (SSD/HDD), chuan ket noi (NVMe/SATA/USB), GPT/MBR, tinh trang suc khoe, serial/firmware va dung luong trong tung phan vung.
- **Thiet bi khac**: Man hinh (hang, model, serial, nam san xuat), pin laptop (dung luong Full/Design, % suc khoe pin, chu ky sac), mang dang ket noi (MAC, toc do link, IPv4, Gateway, DNS, DHCP), thiet bi am thanh.

## Yeu cau

- Windows 10 / 11 (hoac Windows 8/8.1 voi PowerShell 5.1+).
- Khong can cai them thu vien hay phan mem ben ngoai.
- Chay **chi doc** (read-only), khong sua doi cau hinh he thong hay BIOS.

## Cach su dung

### Cach 1: Nhap dup (nhanh nhat)

1. Tai ve hoac `git clone` repository nay.
2. Nhap dup file `Chay_Kiem_Tra_Cau_Hinh.bat`.
   - Muon doc day du muc **TPM** va **suc khoe/chu ky sac pin laptop**, hay chuot phai vao file `.bat` -> chon **Run as administrator**.
3. Ket qua hien thi ngay tren cua so console va tu dong luu thanh 2 file canh script (tu chuyen sang Desktop hoac `%TEMP%` neu thu muc chi doc):
   - `CauHinh_<TenMay>_<ThoiGian>.txt`
   - `CauHinh_<TenMay>_<ThoiGian>.json`

### Cach 2: Chay truc tiep bang PowerShell

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Get-PCSpecs.ps1
```

Cac tham so tuy chon:

| Tham so | Y nghia |
| --- | --- |
| `-OutputDir "D:\BaoCao"` | Chon thu muc luu file bao cao |
| `-NoPause` | Khong dung cho bam phim khi chay xong (tien chay tu dong) |
| `-NoJson` | Chi xuat file `.txt` |
| `-NoTxt` | Chi xuat file `.json` |

Vi du:

```powershell
.\Get-PCSpecs.ps1 -OutputDir "D:\BaoCao" -NoPause
```

## Cau truc thu muc

- `Get-PCSpecs.ps1` - Script chinh thu thap va xuat bao cao (UTF-8 BOM + CRLF).
- `Chay_Kiem_Tra_Cau_Hinh.bat` - File khoi chay nhanh cho Windows.

## Ghi chu

- `Get-PCSpecs.ps1` duoc luu voi **UTF-8 BOM** va **CRLF** (dung tieng Viet khong dau de tranh loi hien thi tren Windows PowerShell 5.1 va console).
- `.gitignore` mac dinh bo qua cac file bao cao `CauHinh_*.txt` / `CauHinh_*.json` de tranh commit nham thong tin may ca nhan.
