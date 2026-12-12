# TweakPacker 1.2.7

**Backup và khôi phục tweak đã cài — đóng trọn bộ .deb kèm luôn thông số, restore ngay trên máy.**

Chào mọi người, mình là Quoc. TweakPacker là app mình viết cho chính mình trước, vì mình vọc tweak gần như mỗi ngày và gặp đi gặp lại mấy chuyện rất khó chịu: cài thử một tweak, chỉnh thông số tới lui cả buổi mới ưng, hôm sau gỡ ra thử cái khác, tới lúc muốn quay lại thì phải cài lại từ đầu rồi chỉnh lại từ đầu. Có tweak thì repo đóng cửa mất tiêu, file .deb ngày xưa không còn chỗ nào tải lại nữa. IAmLazy trên thị trường cũng làm được chuyện đóng gói lại, nhưng mình muốn một bản của riêng mình: chọn được từng tweak, backup luôn cả thông số đã chỉnh, và quan trọng nhất là khôi phục lại được ngay trong app chứ không phải lọ mọ chép file bằng Filza. Thế là có TweakPacker.

## Có gì mới ở 1.2.7

- Prefs nhúng chuẩn hoá đường dẫn jbroot-relative (hết lọt đường preboot), kiểm tra không trừ oan prefs nhúng.
- Chia sẻ sau backup đúng file thật (zip/thư mục), Kho quét thư mục đích tuỳ chọn, đợt mới ghim đầu.
- Tab Kiểm tra chọn dạng máy đích; khử trùng cảnh báo; vá Mach-O đường tương đối ngắn nhất + @rpath/header pad.

## Có gì mới ở 1.2.6

- Bỏ trần 100 repo khi đọc nguồn Sileo: máy có khoảng 257 repo thật vẫn đọc đủ, kèm vào zip backup và xuất/nhập bình thường. Vẫn kiểm tra định dạng nghiêm ngặt từng dòng/stanza, loại URL không hợp lệ, khử trùng, log số repo từng file nguồn và tổng số để đối chiếu.

## Có gì mới ở 1.2.5
- Prefs tự động kèm chỉ lấy đúng domain chính xác (package ID/bundle ID/defaults trong PreferenceBundle); file khớp mảnh tên thành ứng viên tick xác nhận ở trang chi tiết tweak, không gom nhầm prefs tweak khác/thùng rác nữa.
- Chỉ mục prefs toàn máy dựng một lần cho cả đợt backup (cache 10 phút), không quét lại 60–90 giây cho từng tweak.
- Kiểm tra .deb chấm theo dạng máy đích và trừ điểm từng khoản kèm lý do trong log/báo cáo.
- Thẻ Repo thứ ba trong Kho backup: xuất toàn bộ repo Sileo dạng .txt hoặc .zip, kèm repo vào zip backup (mặc định bật), nhập repo tick chọn, trùng ghi "đã có sẵn", báo cáo thêm/trùng/lỗi.

## Có gì mới ở 1.2.3
- Hỗ trợ roothide (Relaxin) thật: app tự dò jbroot đường dẫn ngẫu nhiên từ vị trí app, helper/postinst/uicache/dpkg đều theo jbroot đó; bản roothide và rootless cùng phiên bản 1.2.3, phân biệt bằng tên file.
- Icon tweak tải thật ở nền và điền dần vào danh sách; ảnh tạm không còn bị lưu cứng vào bộ nhớ đệm nên icon thật luôn được thử lại, bộ nhớ đệm icon cũ tự xoá một lần khi nâng cấp.
- Mọi màn con đều có nút **Quay lại** rõ ràng ở góc trái trên (màn trình bày thì **Đóng**), vuốt từ mép trái để lùi cũng bật; nút chức năng cũ vẫn giữ nguyên.

## Có gì mới ở 1.2.2
- Sửa báo "thiếu 1 file" oan: /var/jb là symlink jailbreak, không còn bị tính thiếu; symlink đích dài được đóng gói bằng GNU longlink. Mọi báo thiếu file đều liệt kê tên + đường dẫn đầy đủ + loại file.
- Rà prefs toàn máy qua helper root: container app, group container, Application Support, Documents, file .json/.db, entry PreferenceLoader; nút "Tìm prefs toàn máy" ở trang chi tiết tweak, hiện mọi đường dẫn tìm thấy.
- Sửa văng khi lọc Roothide/Rootful lúc kho trống; thanh lọc luôn hiện, có trạng thái trống; rà chốt chặn danh sách trống mọi màn.
- Thêm thẻ Kho restore trong tab Kho backup: toàn bộ thư mục đợt/file nén/.deb lẻ nằm sẵn, tick chọn to, chọn tất cả, lọc dạng máy có đếm, lệch dạng tự convert khi restore.

## Có gì mới ở 1.2.1

Bản này sửa tận gốc lỗi "backup lúc nào cũng thiếu prefs" và gộp toàn bộ ý tưởng đã chốt:

- **Helper root:** app kèm helper setuid root (postinst đặt quyền) để đọc prefs đúng đường dẫn gốc, restore prefs đúng chủ/quyền + làm mới cache cfprefsd, chạy script cài đặt preinst/postinst + uicache khi restore trong app, và tìm file thiếu trên toàn máy. Helper chỉ nhận lệnh cố định đã kiểm tra đầu vào.
- **Prefs đúng chuẩn:** rà defaults từ mọi plist specifier của PreferenceBundle, cả dạng `<gói>.plist` lẫn `<gói>.*.plist`, ghi đường dẫn gốc + dung lượng + SHA-256 vào manifest, nhúng prefs vào trong .deb và vẫn giữ bản riêng để restore chỉ setting. Tweak chưa từng tạo prefs thì app nói rõ, không báo thiếu mập mờ. Tuỳ chọn kèm dữ liệu riêng của tweak ngoài prefs.
- **Bảng chọn trước khi backup** (cả backup lẻ lẫn tất cả): giữ nguyên/convert Rootless/Roothide/Rootful, hiện + đổi đường dẫn lưu (nhớ lần trước), đặt tên thư mục đợt backup (mặc định ngày giờ vẫn giữ), chọn thư mục hoặc một file .zip (đặt mật khẩu được), kiểm tra dung lượng trống, tiến độ từng tweak + nút huỷ.
- **Convert 3 dạng máy:** đổi bố cục đường dẫn, Architecture + Depends, viết lại plist/script/symlink, kiểm tra lại sau convert và gắn nhãn "convert sạch" hay "convert có cảnh báo" kèm lý do (thiếu lát arm64e, đường dẫn cứng trong binary). File gốc không bị sửa.
- **Tab Kiểm tra .deb:** phần trăm sẵn sàng + thanh đỏ/vàng/xanh (xanh = an toàn, đầy đủ), checklist đủ file/prefs/script/phụ thuộc/dạng máy, quét an toàn script, đọc cả .deb nén gzip/xz/zstd/bzip2. File thiếu hiện rõ từng file kèm nút Mở đường dẫn và Tìm trên máy (tự rà toàn máy, bổ sung vào bản backup). Xuất báo cáo text. Backup xong tự kiểm tra luôn.
- **Import/restore:** nhận file .deb, thư mục, .zip/.tar.gz; hiện danh sách chọn trước, nhãn Rootless/Roothide/Rootful chữ trắng nền xanh lá ở cuối hàng mọi danh sách, convert về dạng máy tuỳ chọn (tự chọn sẵn theo máy), restore tweak+prefs/chỉ tweak/chỉ prefs, chụp snapshot prefs hiện tại trước khi ghi đè, cảnh báo hạ cấp/xung đột/thiếu phụ thuộc, restore hàng loạt dừng ngay khi lỗi và báo rõ phần đã xong.
- **Đợt restore được lưu bền:** đóng app/respring/khởi động lại mở lên vẫn nguyên bảng, mục xong gắn "Đã cài đủ" và khoá, chỉ restore phần còn lại; xoá mục chỉ thủ công (popup nói rõ không gỡ tweak, không xoá backup gốc). Danh sách dài thu gọn 5 hàng + "Còn N tweak nữa — bấm để xổ xuống", tìm kiếm + sắp xếp (lỗi trước/tên/dung lượng/ngày).
- **An toàn restore:** chụp snapshot bản đang cài trước khi ghi đè/hạ cấp, nút "Kiểm tra lại toàn bộ", trùng phiên bản tự tick bản mới nhất (bản cũ gắn nhãn), cảnh báo riêng gói hệ thống nguy hiểm + tương thích iOS/firmware, giữ màn hình sáng + thông báo khi xong, nút Gửi log, nút ? giải thích màu/nhãn dạng máy.
- **Mở app nhanh:** cache danh sách gói theo mtime dpkg status (trần ~20 MB, xem dung lượng + xoá cache trong Cài đặt), dung lượng tweak tính lười ở nền, cache icon trên đĩa, tab App & Tweak quét lười khi mở tab.
- **Kho backup:** nhận diện thư mục đợt theo manifest nên đặt tên tuỳ ý vẫn hiện đúng, lọc theo dạng máy, đổi tên đợt, nén zip đợt cũ, chấm màu kiểm tra. Bản cũ không bao giờ bị xoá khi tweak update trong Sileo — v1 và v2 nằm cạnh nhau.

## Có gì mới ở 1.2.0

- **Tab mới "App & Tweak" — bản đồ chích của cả máy:** xem được từng app đang bị tweak nào chích vào. Ví dụ mở ra là thấy ngay YouTube → uYou, Messenger → các tweak của nó, SpringBoard → cả dàn tweak hệ thống. Có 2 cách xem: theo app (mỗi app có tweak gì) và theo tweak (mỗi tweak chích vào đâu), tìm kiếm được, bấm vào từng tweak thấy tên gói, phiên bản, đang bật hay đã tắt và chích vào những đâu. Tweak nào chích vào mọi app thì gom riêng mục "Toàn hệ thống" cho khỏi rối; tweak nào lọc theo class không gắn được vào app cụ thể cũng có mục riêng ghi rõ. Kể cả dạng app tải ngoài đã nhúng sẵn dylib trong file cài (kiểu bản .ipa đã chích sẵn) app cũng quét ra và ghi rõ "nhúng sẵn trong app" để phân biệt với chích bằng jailbreak. Ý này do chính mình nghĩ ra khi vọc máy: cài nhiều tweak quá, tới lúc app nào lỗi chẳng biết thủ phạm nào đang chích vào nó — giờ mở một chỗ là thấy hết.

## Có gì mới ở 1.1.1

Bản này là bản vá lỗi theo đúng những gì mình gặp khi dùng 1.1.0 trên máy thật:

- **Hết văng app ở cụm nút "Chọn hết" và nút 3 chấm** — nút 3 chấm giờ mở bảng chọn bình thường, không còn dùng menu kiểu mới hay lỗi nữa. App cũng gắn sẵn bộ ghi lỗi: nếu còn chỗ nào văng, file log sẽ ghi rõ văng ở đâu để mình sửa tiếp, không phải đoán mò.
- **Chia sẻ và "Lưu vào Tệp" hết văng** — bảng chia sẻ giờ được mở sau khi hộp thoại trước đóng hẳn, đúng thứ tự iOS muốn.
- **Tìm prefs kỹ hơn hẳn:** bản trước chỉ tìm file thông số ở một chỗ nên nhiều tweak bị báo thiếu prefs. Giờ app dò cả thư mục Preferences của máy lẫn của jbroot, quét cả tên file gần giống (có tweak đặt domain khác hẳn package ID) và cả thư mục riêng của tweak trong Library. Mỗi file tìm thấy đều ghi rõ đường dẫn gốc, restore là trả về đúng chỗ đó.
- **Mở được đường dẫn nơi lưu:** backup xong có nút "Mở thư mục" ngay trong hộp kết quả; trong Kho backup và trong từng bản backup cũng có chỗ mở thẳng thư mục chứa file — mở bằng Filza, bằng Files, hoặc sao chép đường dẫn.
- **Nền ứng dụng tuỳ biến:** thêm tab Cài đặt với 7 kiểu nền — theo hệ thống, đen tuyền, ngọc lục bảo, xanh dương, tím, cam, hồng — hoặc lấy hẳn một ảnh trong thư viện của bạn làm nền. Màu nhấn của app cũng đổi theo cho đồng bộ.

## Nó làm được gì

- **Danh sách tweak rõ ràng:** mở app lên là thấy toàn bộ gói đã cài trên máy, lọc riêng tweak hoặc xem tất cả, có icon, tên, package ID, phiên bản, tác giả, dung lượng. Tìm kiếm theo tên, package ID hay tác giả đều được, sắp xếp theo tên hoặc theo dung lượng tuỳ ý. Nhấn giữ (hoặc vuốt sang) để xem trang chi tiết của từng tweak: đầy đủ thông tin, có file prefs hay không, xem trước cả danh sách file sẽ được đóng gói.
- **Chọn từng cái hoặc backup tất cả:** chạm để chọn từng tweak (dưới màn hình luôn hiện rõ "Đã chọn: n" nên không bao giờ bấm nhầm trạng thái), hoặc một chạm backup toàn bộ tweak trên máy trước khi vọc vạch gì đó nguy hiểm.
- **Backup kèm thông số (prefs):** đây là phần mình tâm đắc nhất. Mỗi bản backup không chỉ có file .deb chứa trọn bộ dylib, bundle, plist của tweak, mà còn kèm file thông số bạn đã chỉnh trong Cài đặt, kèm một bản ghi (manifest) liệt kê package, phiên bản, đường dẫn gốc của từng file và ngày backup. Restore là trả mọi thứ về đúng chỗ cũ, đúng thông số cũ.
- **Tự kiểm tra sau khi backup:** đóng gói xong app tự mở file .deb ra đọc lại, đếm và đối chiếu với danh sách file gốc rồi báo ngay "đủ X/X file". Thiếu file nào là biết liền tại chỗ, không phải tới lúc cần restore mới phát hiện bản backup hỏng.
- **Kho backup theo từng đợt:** mỗi lần backup tạo một thư mục riêng đặt tên theo ngày giờ, backup bao nhiêu lần cũng không ghi đè bản cũ. Trong tab Kho backup xem được từng bản: phiên bản, ngày giờ, dung lượng, có prefs hay không, đủ file hay thiếu. Các bản .deb lẻ do bản 1.0.0 xuất vẫn hiện trong kho và dùng bình thường.
- **Xem trước khi restore:** bấm vào một bản backup là xem được toàn bộ file nằm trong .deb đó trước khi quyết định khôi phục.
- **Restore 2 đường, tuỳ bạn chọn:** một là restore ngay trên máy — app tự chép file, khôi phục thông số, cập nhật cơ sở dữ liệu gói rồi hỏi respring luôn; hai là đưa file .deb sang Sileo cài như gói bình thường. Trước khi restore tại máy, app kiểm tra trước và nói rõ: thiếu gói phụ thuộc thì nó chặn lại và khuyên đi đường Sileo, gói có script cài đặt thì nó cảnh báo vì restore tại máy không chạy được các script đó, restore bản cũ hơn bản đang cài thì nó nhắc đây là hạ cấp. Mình ghét nhất kiểu app làm xong xuôi rồi mới báo lỗi, nên cái nào có nguy cơ là nó nói trước.
- **Chỉ khôi phục thông số:** nhiều khi tweak còn nguyên, chỉ có thông số bị mình chỉnh hư — khôi phục riêng prefs từ bản backup là xong, không cần đụng tới file tweak.
- **So sánh 2 bản backup:** cùng một tweak backup 2 lần ở 2 thời điểm, app chỉ ra file nào thêm, file nào mất, file nào đổi kích thước, phiên bản nào với nào.
- **Xuất báo cáo tổng hợp:** một file text liệt kê toàn bộ gói đã cài kèm phiên bản và tác giả, gửi cho ai cần xem máy bạn đang có gì cũng tiện.
- **Nhật ký trong app:** mọi lần backup, restore, xoá thành công hay thất bại đều ghi lại trong tab Nhật ký, kèm nút chia sẻ file log gỡ lỗi khi cần nhờ người khác xem giúp.
- **Bản đồ App & Tweak:** tab riêng liệt kê mỗi app đang bị tweak nào chích vào (đọc từ chính khai báo của từng tweak, đối chiếu dpkg ra tên gói và phiên bản), gồm cả SpringBoard, nhóm tweak toàn hệ thống, và cả dylib nhúng sẵn trong các app tải ngoài.

## Vài lưu ý thật lòng

- Restore tại máy chép file trực tiếp nên **không chạy script cài đặt (postinst...)** của gói. Phần lớn tweak không cần script vẫn chạy bình thường; tweak nào phụ thuộc script thì app đã cảnh báo trước, cứ đi đường Sileo là chắc ăn nhất.
- File prefs được dò theo 3 lớp: domain của tweak (thường trùng package ID, cộng thêm cấu hình đọc từ PreferenceBundle) trong cả hai thư mục Preferences (của máy và của jbroot); quét tên file gần giống cho các tweak đặt domain lạ; và thư mục riêng của tweak trong Library. Tweak nào giấu thông số ở chỗ lạ hơn nữa thì bản ghi sẽ ghi rõ "không tìm thấy prefs" chứ không im lặng, và file log liệt kê mọi đường app đã kiểm để còn biết mà sửa.
- Trước khi ghi vào cơ sở dữ liệu gói, app luôn sao lưu file dpkg status vào thư mục `dpkg-snapshots` trong thư mục TweakPacker, có chuyện gì còn đường lui.
- File backup nằm ở `Documents/TweakPacker` trên máy, mở Filza lên là thấy, chép ra ngoài thoải mái.

## Yêu cầu

- Máy đã jailbreak, iOS 15 trở lên. Bản thân mình dùng Dopamine (rootless) trên iPhone 12 Pro, iOS 16.3.1. Có đủ bản rootful / rootless / roothide.
- Package: `com.anhdang.tweakpacker` — app độc lập, không chích vào SpringBoard, không cần respring khi cài.

## Build từ source

Dự án Theos dạng application. Đẩy source lên GitHub, workflow có sẵn trong `.github/workflows/build.yml` (chạy trên macos-latest, tự cài Theos + ldid) sẽ build cả 3 bản rootful / rootless / roothide. Nhớ: sau khi sửa workflow phải commit mới, bấm Re-run là nó chạy lại workflow cũ đó.

Cảm ơn mọi người đã ghé xem. Ai dùng thấy lỗi hay có ý tưởng gì hay thì cứ góp ý, mình vẫn đang hoàn thiện nó tiếp.

— Quoc
