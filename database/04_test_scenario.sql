/* =========================================================
   StockTrade - 04_test_scenario.sql
   Kịch bản kiểm thử nghiệp vụ. Chạy ngay sau 03_seed.sql
   ========================================================= */
USE StockTrade;
GO
SET NOCOUNT ON;

DECLARE @An    INT = (SELECT AccountId FROM dbo.Accounts WHERE IdNumber = '001201000001');
DECLARE @Binh  INT = (SELECT AccountId FROM dbo.Accounts WHERE IdNumber = '001201000002');
DECLARE @Cuong INT = (SELECT AccountId FROM dbo.Accounts WHERE IdNumber = '001201000003');
DECLARE @o BIGINT;

PRINT N'--- TC1: Bình mua 600 FPT giá 121.000 ---';
PRINT N'Kỳ vọng: khớp 300 @120.500 (lệnh bán giá thấp hơn ưu tiên trước) + 300 @121.000';
EXEC dbo.sp_Order_Place @Binh, 'FPT', 'B', 121000, 600, @o OUTPUT;
EXEC dbo.sp_Report_Trades @Binh;
EXEC dbo.sp_Report_Orders @Cuong;   -- lệnh 500 @121.000 của Cường: khớp một phần 300

PRINT N'--- TC2: Cường hủy phần còn lại (200 FPT) => giải tỏa HoldQty ---';
DECLARE @Rest BIGINT = (SELECT TOP 1 OrderId FROM dbo.Orders
                        WHERE AccountId = @Cuong AND Symbol = 'FPT' AND Status = 'P');
EXEC dbo.sp_Order_Cancel @Rest, @Cuong;
EXEC dbo.sp_Report_Portfolio @Cuong;

PRINT N'--- TC3: Các trường hợp lỗi phải bị chặn ---';
BEGIN TRY
    EXEC dbo.sp_Order_Place @Binh, 'FPT', 'B', 150000, 100, @o OUTPUT;   -- vượt trần
END TRY BEGIN CATCH PRINT CONCAT(N'OK, bị chặn: ', ERROR_MESSAGE()); END CATCH;

BEGIN TRY
    EXEC dbo.sp_Order_Place @Binh, 'FPT', 'B', 120000, 150, @o OUTPUT;   -- lô lẻ
END TRY BEGIN CATCH PRINT CONCAT(N'OK, bị chặn: ', ERROR_MESSAGE()); END CATCH;

BEGIN TRY
    EXEC dbo.sp_Order_Place @Binh, 'VCB', 'B', 92000, 10000, @o OUTPUT;  -- 920 triệu > sức mua
END TRY BEGIN CATCH PRINT CONCAT(N'OK, bị chặn: ', ERROR_MESSAGE()); END CATCH;

BEGIN TRY
    EXEC dbo.sp_Order_Place @Binh, 'VNM', 'S', 62000, 100, @o OUTPUT;    -- không có VNM
END TRY BEGIN CATCH PRINT CONCAT(N'OK, bị chặn: ', ERROR_MESSAGE()); END CATCH;

BEGIN TRY
    UPDATE dbo.Orders SET Price = 1000 WHERE OrderId = @o;               -- trigger chặn sửa lệnh
END TRY BEGIN CATCH PRINT CONCAT(N'OK, bị chặn: ', ERROR_MESSAGE()); END CATCH;

PRINT N'--- TC4: Kiểm tra toàn vẹn dữ liệu ---';
-- Tiền phong tỏa phải bằng tổng giá trị lệnh mua đang chờ
SELECT a.AccountNo, a.HoldCash,
       ISNULL(SUM(o.Price * (o.Quantity - o.MatchedQty)), 0) AS ExpectedHold,
       IIF(a.HoldCash = ISNULL(SUM(o.Price * (o.Quantity - o.MatchedQty)), 0), 'OK', 'SAI') AS Result
FROM dbo.Accounts a
LEFT JOIN dbo.Orders o ON o.AccountId = a.AccountId AND o.Side = 'B' AND o.Status IN ('N','P')
GROUP BY a.AccountNo, a.HoldCash;

-- Tổng số lượng cổ phiếu FPT trong hệ thống không đổi sau khi khớp (2000 + 1000)
SELECT Symbol, SUM(Quantity) AS TotalQty FROM dbo.Portfolio GROUP BY Symbol;

EXEC dbo.sp_Report_Market;
SELECT * FROM dbo.vw_AccountSummary;
GO
