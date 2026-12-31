# win-pc-specs

Script PowerShell thu thập đầy đủ cấu hình phần cứng & hệ thống Windows trực tiếp từ hệ điều hành — **không cần vào BIOS/CMOS** và không dùng `wmic` (tương thích Windows 10 và Windows 11, kể cả bản 24H2+).

## Tính năng

- **Hệ thống & Windows**: Hostname, User, Domain/Workgroup, hãng/dòng máy, loại máy (Desktop/Laptop), bản Windows, phiên bản/Build, ngày cài đặt, uptime, trạng thái bản quyền (chỉ đọc trạng thái, **không** trích xuất product key).
- **Mainboard & BIOS/UEFI**: Hãng, model, version, serial mainboard; phiên bản/ngày phát hành BIOS, SMBIOS, Service Tag/Serial máy, chế độ boot (`UEFI` / `Legacy BIOS`), `Secure Boot`, `TPM`.
- **CPU**: Tên, socket, số nhân/luồng, xung nhịp, cache L2/L3, trạng thái ảo hóa `VT-x`/`AMD-V` (xử lý đúng trường hợp Hypervisor đang bật), `SLAT`.
- **RAM**: Tổng dung lượng lắp đặt/khả dụng/đang trống, số khe đang dùng / tổng khe, dung lượng tối đa mainboard hỗ trợ, chi tiết từng thanh (DDR3/4/5, DIMM/SODIMM, dung lượng, bus, hãng, mã part, serial).
- **GPU**: Tên, VRAM đọc ưu tiên từ Registry (`HardwareInformation.qwMemorySize`) để tránh giới hạn 4 GB của WMI `AdapterRAM`, driver/ngày driver, độ phân giải & tần số quét.
- **Ổ cứng & phân vùng**: Model, dung lượng, loại (SSD/HDD), chuẩn kết nối (NVMe/SATA/USB), GPT/MBR, tình trạng sức khỏe, serial/firmware và dung lượng trống từng phân vùng.
- **Thiết bị khác**: Màn hình (hãng, model, serial, năm sản xuất), pin laptop (dung lượng Full/Design, % sức khỏe pin, chu kỳ sạc), mạng đang kết nối (MAC, tốc độ link, IPv4, Gateway, DNS, DHCP), thiết bị âm thanh.

## Yêu cầu

- Windows 10 / 11 (hoặc Windows 8/8.1 với PowerShell 5.1+).
- Không cần cài thêm thư viện hay phần mềm bên ngoài.
- Chạy **chỉ đọc** (read-only), không sửa đổi cấu hình hệ thống hay BIOS.

## Cách sử dụng

### Cách 1: Nhấp đúp (nhanh nhất)

1. Tải về hoặc `git clone` repository này.
2. Nhấp đúp file `Chay_Kiem_Tra_Cau_Hinh.bat`.
   - Muốn đọc đầy đủ mục **TPM** và **sức khỏe/chu kỳ sạc pin laptop**, hãy chuột phải vào file `.bat` → chọn **Run as administrator**.
3. Kết quả hiển thị ngay trên cửa sổ console và tự động lưu thành 2 file cạnh script (tự chuyển sang Desktop hoặc `%TEMP%` nếu thư mục chỉ đọc):
   - `CauHinh_<TenMay>_<ThoiGian>.txt`
   - `CauHinh_<TenMay>_<ThoiGian>.json`

### Cách 2: Chạy trực tiếp bằng PowerShell

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Get-PCSpecs.ps1
```

Các tham số tùy chọn:

| Tham số | Ý nghĩa |
| --- | --- |
| `-OutputDir "D:\BaoCao"` | Chọn thư mục lưu file báo cáo |
| `-NoPause` | Không dừng chờ bấm phím khi chạy xong (tiện chạy tự động) |
| `-NoJson` | Chỉ xuất file `.txt` |
| `-NoTxt` | Chỉ xuất file `.json` |

Ví dụ:

```powershell
.\Get-PCSpecs.ps1 -OutputDir "D:\BaoCao" -NoPause
```

## Cấu trúc thư mục

- `Get-PCSpecs.ps1` — Script chính thu thập và xuất báo cáo (UTF-8 BOM + CRLF).
- `Chay_Kiem_Tra_Cau_Hinh.bat` — File khởi chạy nhanh cho Windows.

## Ghi chú

- `Get-PCSpecs.ps1` được lưu với **UTF-8 BOM** và **CRLF** để hiển thị tiếng Việt chuẩn trên Windows PowerShell 5.1 và Notepad.
- `.gitignore` mặc định bỏ qua các file báo cáo `CauHinh_*.txt` / `CauHinh_*.json` để tránh commit nhầm thông tin máy cá nhân.
