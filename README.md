# StockTrade – Mini hệ thống giao dịch chứng khoán

Ứng dụng desktop mô phỏng nghiệp vụ lõi của một hệ thống giao dịch chứng khoán: mở tài khoản, nạp/rút tiền, đặt lệnh giới hạn (LO), **khớp lệnh liên tục theo ưu tiên giá – thời gian**, phong tỏa/giải tỏa tiền và chứng khoán, hủy lệnh, danh mục đầu tư, sao kê.

Toàn bộ nghiệp vụ được viết bằng **Stored Procedure trên SQL Server**. Ứng dụng **C# WinForms** chỉ gọi procedure qua ADO.NET và hiển thị kết quả, giống mô hình "logic nằm ở CSDL" của nhiều hệ thống core tài chính.

**Công nghệ:** SQL Server (T-SQL), C# .NET 8, WinForms, ADO.NET (Microsoft.Data.SqlClient)

## Cấu trúc

```
database/
  01_schema.sql          Bảng, khóa chính/ngoại, CHECK constraint, index (có filtered index), trigger
  02_procedures.sql      View + stored procedure nghiệp vụ và báo cáo
  03_seed.sql            Dữ liệu mẫu: 7 mã CK, 3 tài khoản, một số lệnh chờ
  04_test_scenario.sql   Kịch bản kiểm thử: khớp lệnh, hủy lệnh, các ca lỗi, kiểm tra toàn vẹn
  oracle/                Cùng nghiệp vụ viết lại bằng Oracle PL/SQL package
src/StockTrade.WinForms/
  Db.cs                  Lớp truy cập dữ liệu ADO.NET
  MainForm.cs            Giao diện: đặt lệnh + bảng dư mua/bán, sổ lệnh, danh mục, sao kê...
```

## Cách chạy

1. Mở SQL Server Management Studio, chạy lần lượt `01_schema.sql` → `02_procedures.sql` → `03_seed.sql`.
   Có thể chạy thêm `04_test_scenario.sql` để xem kết quả các ca kiểm thử. Muốn làm lại từ đầu thì chạy lại từ file 01.
2. Mở `src/StockTrade.WinForms/StockTrade.WinForms.csproj` bằng Visual Studio 2022 rồi bấm F5.
3. Mặc định ứng dụng kết nối `Server=localhost` bằng Windows Authentication. Nếu SQL Server khác (ví dụ `.\SQLEXPRESS`), đặt biến môi trường:
   ```
   setx STOCKTRADE_CONN "Server=.\SQLEXPRESS;Database=StockTrade;Integrated Security=True;TrustServerCertificate=True"
   ```

## Mô hình dữ liệu

| Bảng | Ý nghĩa |
|---|---|
| `Accounts` | Tài khoản nhà đầu tư. `CashBalance` = tổng tiền, `HoldCash` = tiền phong tỏa cho lệnh mua chờ. Sức mua = `CashBalance - HoldCash`. Số TK `058Cxxxxxx` là computed column. |
| `Stocks` | Mã CK, giá tham chiếu, trần, sàn |
| `Portfolio` | Số dư CK. `HoldQty` = KL phong tỏa cho lệnh bán chờ |
| `Orders` | Sổ lệnh. Trạng thái N (chờ), P (khớp một phần), F (khớp hết), C (hủy) |
| `Trades` | Kết quả khớp lệnh (lệnh mua, lệnh bán, giá, KL) |
| `CashTransactions` | Lịch sử biến động tiền |

## Quy tắc nghiệp vụ

**Đặt lệnh (`sp_Order_Place`)**
- Giá phải nằm trong biên độ trần/sàn và là bội số 100đ. KL là bội số 100 (lô chẵn).
- Lệnh mua: phong tỏa `giá × KL` từ sức mua. Lệnh bán: phong tỏa KL chứng khoán khả dụng.
- Ghi lệnh và khớp ngay trong **cùng một transaction**. Lỗi ở bất kỳ bước nào thì toàn bộ được rollback (`SET XACT_ABORT ON` + `THROW`).

**Khớp lệnh (`sp_Order_Match`)**
- Lệnh mua tìm lệnh bán có giá ≤ giá mua, giá thấp nhất trước. Lệnh bán tìm lệnh mua có giá ≥ giá bán, giá cao nhất trước. Cùng giá thì lệnh vào trước khớp trước (`OrderId` tăng dần).
- Giá khớp = giá của lệnh đang chờ trong sổ.
- KL khớp = min(KL còn lại của 2 lệnh). Lặp đến khi lệnh mới khớp hết hoặc không còn lệnh đối ứng.
- Bên mua: giải tỏa tiền theo **giá đặt**, trừ tiền theo **giá khớp** (chênh lệch được trả lại vào sức mua).
- Không cho tự khớp với lệnh của chính tài khoản.
- Dùng `UPDLOCK, ROWLOCK` khi đọc lệnh đối ứng để tránh 2 lệnh cùng khớp vào một lệnh chờ.

**Hủy lệnh (`sp_Order_Cancel`)**: chỉ hủy phần chưa khớp và giải tỏa đúng phần tiền/CK tương ứng.

**Toàn vẹn dữ liệu**: CHECK constraint đảm bảo tiền/KL không âm và `HoldCash ≤ CashBalance`, `HoldQty ≤ Quantity`. Trigger `trg_Orders_Immutable` chặn sửa nội dung lệnh đã đặt.

**Đã đơn giản hóa so với thực tế**: chưa tính phí, thuế; thanh toán T+0 (thực tế T+2); bước giá cố định 100đ; chỉ có lệnh LO, chưa có ATO/ATC/MP; chỉ khớp liên tục, chưa có khớp định kỳ.

## Phiên bản Oracle (PL/SQL)

Thư mục `database/oracle/` chứa cùng mô hình dữ liệu và nghiệp vụ, viết lại cho **Oracle 12c+** dưới dạng package:

| Package | Nội dung |
|---|---|
| `PKG_CASH` | `create_account`, `deposit`, `withdraw`, `get_account_id` |
| `PKG_ORDER` | `place_order`, `cancel_order`, khớp lệnh `match_order` (private) |
| `PKG_REPORT` | Các hàm trả về `SYS_REFCURSOR`: sổ lệnh, danh mục, lịch sử khớp, sao kê, thống kê thị trường |

**Cách chạy** (Oracle XE 21c + SQL Developer):
1. Đăng nhập `SYSTEM` vào service `XEPDB1`, chạy `00_create_user.sql`.
2. Đăng nhập `stocktrade/stocktrade` (service `XEPDB1`), chạy lần lượt `01_schema.sql` → `02_packages.sql` → `03_seed.sql` → `04_test_scenario.sql` bằng **Run Script (F5)**.
3. CSDL cần charset `AL32UTF8` (mặc định của XE) để lưu tiếng Việt.

**Khác biệt so với bản SQL Server:**

| | SQL Server | Oracle |
|---|---|---|
| Tự tăng | `IDENTITY` | `GENERATED ALWAYS AS IDENTITY`, sequence `seq_accounts` |
| Báo lỗi nghiệp vụ | `THROW 50xxx` | `RAISE_APPLICATION_ERROR(-20xxx)` |
| Transaction | `BEGIN TRAN` + `XACT_ABORT` | `SAVEPOINT` + `ROLLBACK TO` trong `EXCEPTION`, `COMMIT` cuối thủ tục |
| Khóa lệnh đối ứng | `UPDLOCK, ROWLOCK` + `TOP 1` trong vòng `WHILE` | Cursor `FOR UPDATE` có `ORDER BY`, duyệt bằng cursor `FOR` loop |
| Thêm/cập nhật danh mục | `UPDATE` rồi `INSERT` nếu `@@ROWCOUNT = 0` | `MERGE` |
| Trả kết quả báo cáo | Procedure `SELECT` | Function trả `SYS_REFCURSOR` |
| Index sổ lệnh | Filtered index `WHERE Status IN ('N','P')` | Index thường `(symbol, side, status, price, order_id)` |
| Giá khớp cuối | `OUTER APPLY ... TOP 1` | `MAX(price) KEEP (DENSE_RANK LAST ORDER BY trade_id)` |

Ứng dụng WinForms hiện chỉ kết nối SQL Server.

## Hướng phát triển

- Cho ứng dụng WinForms kết nối Oracle (Oracle.ManagedDataAccess) và đọc `SYS_REFCURSOR`
- Thêm phí giao dịch, thuế bán, thanh toán T+2
- Khớp lệnh định kỳ ATO/ATC
- Báo cáo NAV theo ngày, lãi/lỗ đã thực hiện
