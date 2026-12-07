/* =========================================================
   StockTrade - 02_procedures.sql
   View + Stored Procedure xử lý nghiệp vụ
   ========================================================= */
USE StockTrade;
GO

/* ---------------------------------------------------------
   VIEW: tổng hợp tài sản từng tài khoản
   --------------------------------------------------------- */
CREATE OR ALTER VIEW dbo.vw_AccountSummary
AS
SELECT  a.AccountId                          AS [ID],
        a.AccountNo                          AS [Số TK],
        a.FullName                           AS [Họ tên],
        a.IdNumber                           AS [CCCD],
        a.Phone                              AS [SĐT],
        a.CashBalance                        AS [Tiền mặt],
        a.HoldCash                           AS [Tiền phong tỏa],
        a.CashBalance - a.HoldCash           AS [Sức mua],
        ISNULL(m.MarketValue, 0)             AS [Giá trị CK],
        a.CashBalance + ISNULL(m.MarketValue, 0) AS [Tổng tài sản]
FROM dbo.Accounts a
OUTER APPLY (
    SELECT SUM(p.Quantity * s.RefPrice) AS MarketValue
    FROM dbo.Portfolio p
    JOIN dbo.Stocks s ON s.Symbol = p.Symbol
    WHERE p.AccountId = a.AccountId
) m;
GO

/* ---------------------------------------------------------
   Mở tài khoản
   --------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.sp_Account_Create
    @FullName  NVARCHAR(100),
    @IdNumber  VARCHAR(12),
    @Phone     VARCHAR(15) = NULL,
    @AccountId INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @FullName = LTRIM(RTRIM(@FullName));

    IF ISNULL(@FullName, '') = ''
        THROW 50011, N'Họ tên không được để trống.', 1;
    IF @IdNumber IS NULL OR LEN(@IdNumber) NOT IN (9, 12) OR @IdNumber LIKE '%[^0-9]%'
        THROW 50012, N'Số CMND/CCCD phải gồm 9 hoặc 12 chữ số.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Accounts WHERE IdNumber = @IdNumber)
        THROW 50013, N'Số CMND/CCCD đã được dùng để mở tài khoản.', 1;

    INSERT dbo.Accounts (FullName, IdNumber, Phone)
    VALUES (@FullName, @IdNumber, NULLIF(LTRIM(RTRIM(@Phone)), ''));

    SET @AccountId = SCOPE_IDENTITY();
END
GO

/* ---------------------------------------------------------
   Nạp tiền
   --------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.sp_Cash_Deposit
    @AccountId INT,
    @Amount    DECIMAL(18,0),
    @Note      NVARCHAR(200) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @Amount IS NULL OR @Amount <= 0
        THROW 50021, N'Số tiền nạp phải lớn hơn 0.', 1;

    BEGIN TRAN;
        UPDATE dbo.Accounts
        SET CashBalance = CashBalance + @Amount
        WHERE AccountId = @AccountId AND Status = 'A';

        IF @@ROWCOUNT = 0
            THROW 50006, N'Tài khoản không tồn tại hoặc đang bị khóa.', 1;

        INSERT dbo.CashTransactions (AccountId, Amount, TxnType, Note)
        VALUES (@AccountId, @Amount, 'DEPOSIT', ISNULL(@Note, N'Nạp tiền'));
    COMMIT;
END
GO

/* ---------------------------------------------------------
   Rút tiền: chỉ rút được phần tiền không bị phong tỏa
   --------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.sp_Cash_Withdraw
    @AccountId INT,
    @Amount    DECIMAL(18,0),
    @Note      NVARCHAR(200) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @Amount IS NULL OR @Amount <= 0
        THROW 50022, N'Số tiền rút phải lớn hơn 0.', 1;

    BEGIN TRAN;
        UPDATE dbo.Accounts
        SET CashBalance = CashBalance - @Amount
        WHERE AccountId = @AccountId
          AND Status = 'A'
          AND CashBalance - HoldCash >= @Amount;

        IF @@ROWCOUNT = 0
            THROW 50023, N'Tài khoản không hợp lệ hoặc số dư khả dụng không đủ.', 1;

        INSERT dbo.CashTransactions (AccountId, Amount, TxnType, Note)
        VALUES (@AccountId, -@Amount, 'WITHDRAW', ISNULL(@Note, N'Rút tiền'));
    COMMIT;
END
GO

/* ---------------------------------------------------------
   Khớp lệnh liên tục theo nguyên tắc ưu tiên GIÁ rồi THỜI GIAN.
   Giá khớp = giá của lệnh đang chờ sẵn trong sổ lệnh.
   Được gọi từ sp_Order_Place ngay sau khi lệnh được ghi nhận.
   --------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.sp_Order_Match
    @OrderId BIGINT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @AccountId INT, @Symbol VARCHAR(10), @Side CHAR(1),
            @Price DECIMAL(18,0), @Remain INT;
    DECLARE @OppId BIGINT, @OppAcc INT, @OppPrice DECIMAL(18,0), @OppRemain INT;
    DECLARE @Qty INT, @TradePrice DECIMAL(18,0), @Value DECIMAL(18,0), @TradeId BIGINT,
            @BuyId BIGINT, @SellId BIGINT, @BuyAcc INT, @SellAcc INT, @BuyLimit DECIMAL(18,0);

    BEGIN TRAN;

    SELECT  @AccountId = AccountId, @Symbol = Symbol, @Side = Side,
            @Price = Price, @Remain = Quantity - MatchedQty
    FROM dbo.Orders WITH (UPDLOCK, ROWLOCK)
    WHERE OrderId = @OrderId AND Status IN ('N','P');

    WHILE @Remain > 0
    BEGIN
        SET @OppId = NULL;

        -- Lệnh đối ứng tốt nhất: mua gặp bán giá thấp nhất, bán gặp mua giá cao nhất;
        -- cùng giá thì lệnh đặt trước (OrderId nhỏ hơn) được khớp trước.
        SELECT TOP (1)
                @OppId = OrderId, @OppAcc = AccountId,
                @OppPrice = Price, @OppRemain = Quantity - MatchedQty
        FROM dbo.Orders WITH (UPDLOCK, ROWLOCK)
        WHERE Symbol = @Symbol
          AND Status IN ('N','P')
          AND Side <> @Side
          AND AccountId <> @AccountId                      -- không tự khớp với chính mình
          AND ( (@Side = 'B' AND Price <= @Price)
             OR (@Side = 'S' AND Price >= @Price) )
        ORDER BY CASE WHEN @Side = 'B' THEN Price END ASC,
                 CASE WHEN @Side = 'S' THEN Price END DESC,
                 OrderId ASC;

        IF @OppId IS NULL BREAK;

        SET @Qty        = IIF(@Remain < @OppRemain, @Remain, @OppRemain);
        SET @TradePrice = @OppPrice;
        SET @Value      = @TradePrice * @Qty;

        IF @Side = 'B'
            SELECT @BuyId = @OrderId, @SellId = @OppId,
                   @BuyAcc = @AccountId, @SellAcc = @OppAcc, @BuyLimit = @Price;
        ELSE
            SELECT @BuyId = @OppId, @SellId = @OrderId,
                   @BuyAcc = @OppAcc, @SellAcc = @AccountId, @BuyLimit = @OppPrice;

        -- 1. Cập nhật khối lượng khớp và trạng thái 2 lệnh
        UPDATE dbo.Orders
        SET MatchedQty = MatchedQty + @Qty,
            Status     = CASE WHEN MatchedQty + @Qty = Quantity THEN 'F' ELSE 'P' END
        WHERE OrderId IN (@BuyId, @SellId);

        -- 2. Ghi nhận giao dịch khớp
        INSERT dbo.Trades (Symbol, BuyOrderId, SellOrderId, Price, Quantity)
        VALUES (@Symbol, @BuyId, @SellId, @TradePrice, @Qty);
        SET @TradeId = SCOPE_IDENTITY();

        -- 3. Bên mua: giải tỏa tiền đã phong tỏa theo giá đặt, trừ tiền theo giá khớp
        UPDATE dbo.Accounts
        SET HoldCash    = HoldCash - @BuyLimit * @Qty,
            CashBalance = CashBalance - @Value
        WHERE AccountId = @BuyAcc;

        -- 4. Bên bán: cộng tiền, trừ chứng khoán đã phong tỏa
        UPDATE dbo.Accounts
        SET CashBalance = CashBalance + @Value
        WHERE AccountId = @SellAcc;

        UPDATE dbo.Portfolio
        SET Quantity = Quantity - @Qty,
            HoldQty  = HoldQty  - @Qty
        WHERE AccountId = @SellAcc AND Symbol = @Symbol;

        -- 5. Bên mua: cộng chứng khoán (chưa có thì thêm dòng mới)
        UPDATE dbo.Portfolio
        SET Quantity = Quantity + @Qty
        WHERE AccountId = @BuyAcc AND Symbol = @Symbol;

        IF @@ROWCOUNT = 0
            INSERT dbo.Portfolio (AccountId, Symbol, Quantity, HoldQty)
            VALUES (@BuyAcc, @Symbol, @Qty, 0);

        -- 6. Lịch sử tiền
        INSERT dbo.CashTransactions (AccountId, Amount, TxnType, RefTradeId, Note)
        VALUES (@BuyAcc,  -@Value, 'BUY',  @TradeId,
                    CONCAT(N'Mua ', @Qty, ' ', @Symbol, N' giá ', @TradePrice)),
               (@SellAcc,  @Value, 'SELL', @TradeId,
                    CONCAT(N'Bán ', @Qty, ' ', @Symbol, N' giá ', @TradePrice));

        SET @Remain = @Remain - @Qty;
    END

    COMMIT;
END
GO

/* ---------------------------------------------------------
   Đặt lệnh giới hạn (LO)
   - Kiểm tra mã CK, giá trong biên độ trần/sàn, bước giá, lô 100
   - Lệnh mua: phong tỏa tiền = giá x KL; lệnh bán: phong tỏa chứng khoán
   - Ghi lệnh rồi khớp ngay với sổ lệnh, tất cả trong 1 transaction
   --------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.sp_Order_Place
    @AccountId INT,
    @Symbol    VARCHAR(10),
    @Side      CHAR(1),
    @Price     DECIMAL(18,0),
    @Quantity  INT,
    @OrderId   BIGINT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Floor DECIMAL(18,0), @Ceiling DECIMAL(18,0);

    IF @Side IS NULL OR @Side NOT IN ('B','S')
        THROW 50001, N'Chiều lệnh không hợp lệ (B: mua, S: bán).', 1;
    IF @Quantity IS NULL OR @Quantity <= 0 OR @Quantity % 100 <> 0
        THROW 50002, N'Khối lượng phải là bội số của 100 (lô chẵn).', 1;

    SELECT @Floor = FloorPrice, @Ceiling = CeilingPrice
    FROM dbo.Stocks WHERE Symbol = @Symbol;

    IF @Floor IS NULL
        THROW 50003, N'Mã chứng khoán không tồn tại.', 1;
    IF @Price IS NULL OR @Price < @Floor OR @Price > @Ceiling
        THROW 50004, N'Giá đặt nằm ngoài biên độ trần/sàn.', 1;
    IF @Price % 100 <> 0
        THROW 50005, N'Giá đặt phải là bội số của 100 đồng.', 1;

    BEGIN TRAN;

        IF NOT EXISTS (SELECT 1 FROM dbo.Accounts WITH (UPDLOCK, HOLDLOCK)
                       WHERE AccountId = @AccountId AND Status = 'A')
            THROW 50006, N'Tài khoản không tồn tại hoặc đang bị khóa.', 1;

        IF @Side = 'B'
        BEGIN
            UPDATE dbo.Accounts
            SET HoldCash = HoldCash + @Price * @Quantity
            WHERE AccountId = @AccountId
              AND CashBalance - HoldCash >= @Price * @Quantity;

            IF @@ROWCOUNT = 0
                THROW 50007, N'Sức mua không đủ để đặt lệnh.', 1;
        END
        ELSE
        BEGIN
            UPDATE dbo.Portfolio
            SET HoldQty = HoldQty + @Quantity
            WHERE AccountId = @AccountId
              AND Symbol = @Symbol
              AND Quantity - HoldQty >= @Quantity;

            IF @@ROWCOUNT = 0
                THROW 50008, N'Không đủ chứng khoán khả dụng để bán.', 1;
        END

        INSERT dbo.Orders (AccountId, Symbol, Side, Price, Quantity)
        VALUES (@AccountId, @Symbol, @Side, @Price, @Quantity);

        SET @OrderId = SCOPE_IDENTITY();

        EXEC dbo.sp_Order_Match @OrderId = @OrderId;

    COMMIT;
END
GO

/* ---------------------------------------------------------
   Hủy lệnh: hủy phần chưa khớp, giải tỏa tiền / chứng khoán
   --------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.sp_Order_Cancel
    @OrderId   BIGINT,
    @AccountId INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Side CHAR(1), @Symbol VARCHAR(10), @Price DECIMAL(18,0), @Remain INT;

    BEGIN TRAN;
        SELECT @Side = Side, @Symbol = Symbol, @Price = Price,
               @Remain = Quantity - MatchedQty
        FROM dbo.Orders WITH (UPDLOCK, ROWLOCK)
        WHERE OrderId = @OrderId
          AND AccountId = @AccountId
          AND Status IN ('N','P');

        IF @Side IS NULL
            THROW 50010, N'Lệnh không tồn tại, không thuộc tài khoản này hoặc đã khớp hết/đã hủy.', 1;

        UPDATE dbo.Orders
        SET Status = 'C', CancelledAt = SYSDATETIME()
        WHERE OrderId = @OrderId;

        IF @Side = 'B'
            UPDATE dbo.Accounts
            SET HoldCash = HoldCash - @Price * @Remain
            WHERE AccountId = @AccountId;
        ELSE
            UPDATE dbo.Portfolio
            SET HoldQty = HoldQty - @Remain
            WHERE AccountId = @AccountId AND Symbol = @Symbol;
    COMMIT;
END
GO

/* ---------------------------------------------------------
   Báo cáo / tra cứu
   --------------------------------------------------------- */

-- Độ sâu sổ lệnh: 10 mức giá tốt nhất mỗi bên
CREATE OR ALTER PROCEDURE dbo.sp_OrderBook
    @Symbol VARCHAR(10),
    @Side   CHAR(1)
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (10)
           Price                      AS [Giá],
           SUM(Quantity - MatchedQty) AS [KL chờ],
           COUNT(*)                   AS [Số lệnh]
    FROM dbo.Orders
    WHERE Symbol = @Symbol AND Side = @Side AND Status IN ('N','P')
    GROUP BY Price
    ORDER BY CASE WHEN @Side = 'B' THEN Price END DESC,
             CASE WHEN @Side = 'S' THEN Price END ASC;
END
GO

-- Sổ lệnh của một tài khoản
CREATE OR ALTER PROCEDURE dbo.sp_Report_Orders
    @AccountId INT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT o.OrderId    AS [Số hiệu lệnh],
           o.CreatedAt  AS [Thời gian],
           o.Symbol     AS [Mã],
           CASE o.Side WHEN 'B' THEN N'Mua' ELSE N'Bán' END AS [Lệnh],
           o.Price      AS [Giá đặt],
           o.Quantity   AS [KL đặt],
           o.MatchedQty AS [KL khớp],
           CASE WHEN o.Status IN ('N','P') THEN o.Quantity - o.MatchedQty ELSE 0 END AS [KL chờ],
           CASE o.Status WHEN 'N' THEN N'Chờ khớp'
                         WHEN 'P' THEN N'Khớp một phần'
                         WHEN 'F' THEN N'Khớp hết'
                         WHEN 'C' THEN N'Đã hủy' END AS [Trạng thái]
    FROM dbo.Orders o
    WHERE o.AccountId = @AccountId
    ORDER BY o.OrderId DESC;
END
GO

-- Danh mục đầu tư: giá mua bình quân tính từ lịch sử khớp lệnh mua
CREATE OR ALTER PROCEDURE dbo.sp_Report_Portfolio
    @AccountId INT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT p.Symbol                 AS [Mã],
           p.Quantity               AS [Tổng KL],
           p.HoldQty                AS [KL chờ bán],
           p.Quantity - p.HoldQty   AS [KL khả dụng],
           b.AvgPrice               AS [Giá mua TB],
           s.RefPrice               AS [Giá TC],
           p.Quantity * s.RefPrice  AS [Giá trị TT],
           CASE WHEN b.AvgPrice IS NULL THEN NULL
                ELSE (s.RefPrice - b.AvgPrice) * p.Quantity END AS [Lãi/lỗ tạm tính]
    FROM dbo.Portfolio p
    JOIN dbo.Stocks s ON s.Symbol = p.Symbol
    OUTER APPLY (
        SELECT CAST(SUM(t.Price * t.Quantity) / NULLIF(SUM(t.Quantity), 0) AS DECIMAL(18,0)) AS AvgPrice
        FROM dbo.Trades t
        JOIN dbo.Orders o ON o.OrderId = t.BuyOrderId
        WHERE o.AccountId = p.AccountId AND t.Symbol = p.Symbol
    ) b
    WHERE p.AccountId = @AccountId AND p.Quantity > 0
    ORDER BY p.Symbol;
END
GO

-- Lịch sử khớp lệnh của một tài khoản (cả mua và bán)
CREATE OR ALTER PROCEDURE dbo.sp_Report_Trades
    @AccountId INT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT t.TradeId   AS [Số hiệu khớp],
           t.TradeTime AS [Thời gian],
           t.Symbol    AS [Mã],
           CASE WHEN ob.AccountId = @AccountId THEN N'Mua' ELSE N'Bán' END AS [Lệnh],
           t.Price     AS [Giá khớp],
           t.Quantity  AS [KL khớp],
           t.Price * t.Quantity AS [Giá trị]
    FROM dbo.Trades t
    JOIN dbo.Orders ob ON ob.OrderId = t.BuyOrderId
    JOIN dbo.Orders os ON os.OrderId = t.SellOrderId
    WHERE ob.AccountId = @AccountId OR os.AccountId = @AccountId
    ORDER BY t.TradeId DESC;
END
GO

-- Sao kê tiền
CREATE OR ALTER PROCEDURE dbo.sp_Report_Cash
    @AccountId INT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TxnId     AS [Số hiệu GD],
           CreatedAt AS [Thời gian],
           TxnType   AS [Loại],
           Amount    AS [Số tiền],
           SUM(Amount) OVER (ORDER BY TxnId ROWS UNBOUNDED PRECEDING) AS [Số dư sau GD],
           Note      AS [Diễn giải]
    FROM dbo.CashTransactions
    WHERE AccountId = @AccountId
    ORDER BY TxnId DESC;
END
GO

-- Thống kê thị trường trong ngày theo mã
CREATE OR ALTER PROCEDURE dbo.sp_Report_Market
    @Day DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @Day = ISNULL(@Day, CAST(SYSDATETIME() AS DATE));

    SELECT s.Symbol      AS [Mã],
           s.Exchange    AS [Sàn],
           s.RefPrice    AS [Giá TC],
           s.CeilingPrice AS [Trần],
           s.FloorPrice  AS [Sàn giá],
           l.LastPrice   AS [Giá khớp cuối],
           CAST((l.LastPrice - s.RefPrice) * 100.0 / s.RefPrice AS DECIMAL(6,2)) AS [+/- %],
           a.HighPrice   AS [Cao nhất],
           a.LowPrice    AS [Thấp nhất],
           ISNULL(a.TotalQty, 0)   AS [Tổng KL],
           ISNULL(a.TotalValue, 0) AS [Tổng GT]
    FROM dbo.Stocks s
    OUTER APPLY (
        SELECT MAX(t.Price) AS HighPrice, MIN(t.Price) AS LowPrice,
               SUM(t.Quantity) AS TotalQty, SUM(t.Price * t.Quantity) AS TotalValue
        FROM dbo.Trades t
        WHERE t.Symbol = s.Symbol
          AND t.TradeTime >= @Day AND t.TradeTime < DATEADD(DAY, 1, @Day)
    ) a
    OUTER APPLY (
        SELECT TOP (1) t.Price AS LastPrice
        FROM dbo.Trades t
        WHERE t.Symbol = s.Symbol
          AND t.TradeTime >= @Day AND t.TradeTime < DATEADD(DAY, 1, @Day)
        ORDER BY t.TradeId DESC
    ) l
    ORDER BY ISNULL(a.TotalValue, 0) DESC, s.Symbol;
END
GO
