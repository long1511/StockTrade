/* =========================================================
   StockTrade - 03_seed.sql : Dữ liệu mẫu
   Chạy sau 01_schema.sql và 02_procedures.sql (CSDL mới tạo)
   ========================================================= */
USE StockTrade;
GO
SET NOCOUNT ON;

/* Mã chứng khoán: trần/sàn tính theo biên độ HOSE ±7%, HNX ±10%, làm tròn bước giá 100đ */
INSERT dbo.Stocks (Symbol, CompanyName, Exchange, RefPrice, CeilingPrice, FloorPrice)
SELECT Symbol, CompanyName, Exchange, RefPrice,
       FLOOR(RefPrice * (1 + Band) / 100) * 100,
       CEILING(RefPrice * (1 - Band) / 100) * 100
FROM (VALUES
    ('FPT', N'CTCP FPT',                              'HOSE', 120000, 0.07),
    ('VNM', N'CTCP Sữa Việt Nam',                     'HOSE',  62000, 0.07),
    ('HPG', N'CTCP Tập đoàn Hòa Phát',                'HOSE',  26500, 0.07),
    ('VCB', N'NH TMCP Ngoại thương Việt Nam',         'HOSE',  92000, 0.07),
    ('MWG', N'CTCP Đầu tư Thế Giới Di Động',          'HOSE',  58000, 0.07),
    ('SSI', N'CTCP Chứng khoán SSI',                  'HOSE',  31500, 0.07),
    ('SHS', N'CTCP Chứng khoán Sài Gòn - Hà Nội',     'HNX',   15000, 0.10)
) v (Symbol, CompanyName, Exchange, RefPrice, Band);

/* Tài khoản + nạp tiền */
DECLARE @An INT, @Binh INT, @Cuong INT, @o BIGINT;

EXEC dbo.sp_Account_Create N'Nguyễn Văn An',  '001201000001', '0912000001', @An OUTPUT;
EXEC dbo.sp_Account_Create N'Trần Thị Bình', '001201000002', '0912000002', @Binh OUTPUT;
EXEC dbo.sp_Account_Create N'Lê Minh Cường', '001201000003', '0912000003', @Cuong OUTPUT;

EXEC dbo.sp_Cash_Deposit @An,    500000000, N'Nạp tiền ban đầu';
EXEC dbo.sp_Cash_Deposit @Binh,  300000000, N'Nạp tiền ban đầu';
EXEC dbo.sp_Cash_Deposit @Cuong, 1000000000, N'Nạp tiền ban đầu';

/* Chứng khoán đã lưu ký sẵn */
INSERT dbo.Portfolio (AccountId, Symbol, Quantity) VALUES
    (@An,    'FPT', 2000), (@An,    'VNM', 1000),
    (@Binh,  'HPG', 5000),
    (@Cuong, 'FPT', 1000), (@Cuong, 'SSI', 3000);

/* Một số lệnh chờ trong sổ lệnh */
EXEC dbo.sp_Order_Place @Cuong, 'FPT', 'S', 121000,  500, @o OUTPUT;
EXEC dbo.sp_Order_Place @Cuong, 'FPT', 'S', 120500,  300, @o OUTPUT;
EXEC dbo.sp_Order_Place @An,    'HPG', 'B',  26000, 2000, @o OUTPUT;
EXEC dbo.sp_Order_Place @Binh,  'HPG', 'S',  26800, 1000, @o OUTPUT;

SELECT * FROM dbo.vw_AccountSummary;
GO
