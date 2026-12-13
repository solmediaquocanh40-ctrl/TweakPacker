# TweakPacker

Sao lưu và khôi phục tweak đã cài trên máy jailbreak.

## Tính năng

- **Backup tweak thành .deb**: chọn một hoặc nhiều tweak đã cài, đóng gói trọn bộ file kèm file setting (prefs) và dữ liệu của tweak. Lưu dạng thư mục hoặc một file nén .zip, có thể đặt mật khẩu, chia sẻ trực tiếp từ app.
- **Convert dạng máy**: chuyển đổi gói giữa rootless, roothide và rootful khi backup hoặc restore, kèm nhãn cảnh báo rõ ràng cho gói cần lưu ý.
- **Kiểm tra .deb và file nén**: chấm điểm sẵn sàng theo màu xanh/vàng/đỏ, liệt kê rõ file thiếu, file thừa và file lệch dung lượng/mã kiểm tra kèm tên và đường dẫn.
- **Restore trong app**: tick chọn từ Kho restore, cài gói kèm script cài đặt, khôi phục setting đúng vị trí, có bản chụp dự phòng để quay lui.
- **Kho backup / Kho restore**: quản lý các đợt sao lưu, lọc theo dạng máy, xoá từng mục, nhiều mục hoặc tất cả.
- **Repo Sileo**: xuất và nhập danh sách repo dạng .txt hoặc .zip, tick chọn từng repo, kèm danh sách repo vào file nén backup.
- **App & Tweak**: xem tweak nào đang tiêm vào app nào.
- **Báo cáo lỗi**: gửi file log kèm thông tin máy ngay trong app (mục Cài đặt) để được kiểm tra và sửa lỗi.
- **Kiểm tra cập nhật**: tự kiểm tra bản mới từ AD Repo khi mở app, có bản mới sẽ báo và mở Sileo để cập nhật.
- Giao diện tiếng Việt, hỗ trợ máy rootless, roothide và rootful.

## Cài đặt

Cài file .deb đúng dạng máy của bạn (rootless / roothide / rootful) bằng Sileo hoặc trình quản lý gói, sau đó respring.

## Mặc định

- Kèm prefs và dữ liệu của tweak: bật.
- Kèm danh sách repo vào file nén backup: bật.
- Dạng máy khi backup: giữ nguyên.
- Thư mục lưu backup: `/var/mobile/Documents/TweakPacker`.
