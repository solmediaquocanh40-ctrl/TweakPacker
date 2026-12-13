# ADLog — module Báo cáo lỗi + Kiểm tra cập nhật dùng chung

Dùng cho mọi tweak/IPA của AD. Hai tính năng:

1. **Báo cáo lỗi**: gom log + thông tin máy (model, iOS, dạng máy
   rootless/roothide/rootful), gửi file log về Telegram bot **@ADRepoLogBot**
   bằng Bot API `sendDocument`.
2. **Kiểm tra cập nhật**: đọc file `Packages` của AD Repo
   (https://solmedia13.github.io/ad-repo/), có bản mới thì hiện hộp thoại
   "Mở Sileo cập nhật" (`sileo://source/https://solmedia13.github.io/ad-repo/`).
   Tự động kiểm tra tối đa 1 lần/ngày, im lặng nếu không có bản mới.

## Token bot — không nằm trong source

Token **không bao giờ** commit vào repo. Luồng đúng:

- Thêm 2 GitHub Actions secret vào repo build: `ADLOG_BOT_TOKEN` và
  `ADLOG_CHAT_ID` (Settings → Secrets and variables → Actions).
  `ADLOG_CHAT_ID` là **channel id của kênh Telegram riêng** (dạng `-100...`,
  bot làm admin kênh) — app gửi log vào kênh, bridge nhận qua `channel_post`.
  Gửi vào chat riêng thì `getUpdates` không thấy tin bot tự gửi.
- Workflow chạy `python3 ADLog/tools/gen_adlog_secrets.py` trước khi build:
  script sinh `ADLog/ADLogSecrets.h` ngay trong CI, token bị **tách mảnh +
  XOR**, app chỉ ghép lại đúng lúc gửi. File sinh ra đã nằm trong
  `.gitignore`, không commit.
- Chưa có secret: build vẫn thành công, nút "Báo cáo lỗi" tự chuyển sang
  **chia sẻ file log / mở t.me/ADRepoLogBot**.

Lưu ý: tách mảnh + XOR chỉ chống đọc trộm kiểu `strings` đơn giản, không
phải bảo mật tuyệt đối — ai quyết tâm vẫn moi được token từ binary. Nếu token
lộ, thu hồi/tạo lại bằng BotFather rồi cập nhật secret và build lại.

## Tích hợp vào project khác

1. Copy thư mục `ADLog/` vào project, thêm `ADLog/ADLog.m` vào `*_FILES`
   trong Makefile.
2. Thêm `ADLog/ADLogSecrets.h` vào `.gitignore`.
3. Thêm bước sinh secrets vào workflow (trước bước build, mỗi job):

   ```yaml
   - name: Generate ADLog secrets
     env:
       ADLOG_BOT_TOKEN: ${{ secrets.ADLOG_BOT_TOKEN }}
       ADLOG_CHAT_ID: ${{ secrets.ADLOG_CHAT_ID }}
     run: python3 ADLog/tools/gen_adlog_secrets.py
   ```

4. Gọi trong code:

   ```objc
   #import "ADLog/ADLog.h"

   // Nút Báo cáo lỗi
   [ADLog reportErrorWithPackage:@"com.anhdang.tweakpacker"
                         version:@"1.2.10"
                         logText:logString
                       extraInfo:nil
              fromViewController:self];

   // Kiểm tra cập nhật lúc mở app (tự giới hạn 1 lần/ngày)
   [ADLog checkForUpdatePackage:@"com.anhdang.tweakpacker"
                 currentVersion:@"1.2.10"
                        repoURL:@"https://solmedia13.github.io/ad-repo/"];
   ```

   Nút kiểm tra thủ công dùng bản `force:YES completion:...` để bỏ qua
   giới hạn ngày và nhận kết quả báo lại cho người dùng.
