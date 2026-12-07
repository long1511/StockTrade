/* =========================================================
   StockTrade - Mini hệ thống giao dịch chứng khoán
   01_schema.sql : Tạo CSDL, bảng, ràng buộc, index
   Chạy trên SQL Server 2016 SP1 trở lên (SSMS: F5)
   ========================================================= */
IF DB_ID('StockTrade') IS NULL
    CREATE DATABASE StockTrade;
GO
USE StockTrade;
GO

/* Xóa theo thứ tự khóa ngoại để có thể chạy lại script */
IF OBJECT_ID('dbo.CashTransactions') IS NOT NULL DROP TABLE dbo.CashTransactions;
IF OBJECT_ID('dbo.Trades')           IS NOT NULL DROP TABLE dbo.Trades;
IF OBJECT_ID('dbo.Orders')           IS NOT NULL DROP TABLE dbo.Orders;
IF OBJECT_ID('dbo.Portfolio')        IS NOT NULL DROP TABLE dbo.Portfolio;
IF OBJECT_ID('dbo.Stocks')           IS NOT NULL DROP TABLE dbo.Stocks;
IF OBJECT_ID('dbo.Accounts')         IS NOT NULL DROP TABLE dbo.Accounts;
GO

/* Tài khoản giao dịch của nhà đầu tư */
CREATE TABLE dbo.Accounts (
    AccountId   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Accounts PRIMARY KEY,
    -- Số tài khoản dạng 058Cxxxxxx, sinh tự động từ AccountId
    AccountNo   AS CAST('058C' + RIGHT('000000' + CAST(AccountId AS VARCHAR(10)), 6) AS VARCHAR(10)) PERSISTED,
    FullName    NVARCHAR(100) NOT NULL,
    IdNumber    VARCHAR(12)   NOT NULL CONSTRAINT UQ_Accounts_IdNumber UNIQUE,
    Phone       VARCHAR(15)   NULL,
    CashBalance DECIMAL(18,0) NOT NULL CONSTRAINT DF_Accounts_Cash DEFAULT 0,
    HoldCash    DECIMAL(18,0) NOT NULL CONSTRAINT DF_Accounts_Hold DEFAULT 0,   -- tiền phong tỏa cho lệnh mua chờ khớp
    Status      CHAR(1)       NOT NULL CONSTRAINT DF_Accounts_Status DEFAULT 'A', -- A: hoạt động, L: khóa
    CreatedAt   DATETIME2(3)  NOT NULL CONSTRAINT DF_Accounts_Created DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_Accounts_AccountNo UNIQUE (AccountNo),
    CONSTRAINT CK_Accounts_Cash   CHECK (CashBalance >= 0),
    CONSTRAINT CK_Accounts_Hold   CHECK (HoldCash >= 0 AND HoldCash <= CashBalance),
    CONSTRAINT CK_Accounts_Status CHECK (Status IN ('A','L'))
);

/* Danh mục mã chứng khoán và giá tham chiếu / trần / sàn trong ngày */
CREATE TABLE dbo.Stocks (
    Symbol       VARCHAR(10)   NOT NULL CONSTRAINT PK_Stocks PRIMARY KEY,
    CompanyName  NVARCHAR(200) NOT NULL,
    Exchange     VARCHAR(10)   NOT NULL,
    RefPrice     DECIMAL(18,0) NOT NULL,
    CeilingPrice DECIMAL(18,0) NOT NULL,
    FloorPrice   DECIMAL(18,0) NOT NULL,
    CONSTRAINT CK_Stocks_Exchange CHECK (Exchange IN ('HOSE','HNX','UPCOM')),
    CONSTRAINT CK_Stocks_Band     CHECK (FloorPrice <= RefPrice AND RefPrice <= CeilingPrice)
);

/* Số dư chứng khoán của từng tài khoản */
CREATE TABLE dbo.Portfolio (
    AccountId INT         NOT NULL CONSTRAINT FK_Portfolio_Account REFERENCES dbo.Accounts(AccountId),
    Symbol    VARCHAR(10) NOT NULL CONSTRAINT FK_Portfolio_Stock   REFERENCES dbo.Stocks(Symbol),
    Quantity  INT         NOT NULL CONSTRAINT DF_Portfolio_Qty  DEFAULT 0,
    HoldQty   INT         NOT NULL CONSTRAINT DF_Portfolio_Hold DEFAULT 0,   -- KL phong tỏa cho lệnh bán chờ khớp
    CONSTRAINT PK_Portfolio PRIMARY KEY (AccountId, Symbol),
    CONSTRAINT CK_Portfolio_Qty CHECK (Quantity >= 0 AND HoldQty >= 0 AND HoldQty <= Quantity)
);

/* Sổ lệnh */
CREATE TABLE dbo.Orders (
    OrderId     BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Orders PRIMARY KEY,  -- tăng dần => dùng làm ưu tiên thời gian
    AccountId   INT           NOT NULL CONSTRAINT FK_Orders_Account REFERENCES dbo.Accounts(AccountId),
    Symbol      VARCHAR(10)   NOT NULL CONSTRAINT FK_Orders_Stock   REFERENCES dbo.Stocks(Symbol),
    Side        CHAR(1)       NOT NULL,                 -- B: mua, S: bán
    Price       DECIMAL(18,0) NOT NULL,
    Quantity    INT           NOT NULL,
    MatchedQty  INT           NOT NULL CONSTRAINT DF_Orders_Matched DEFAULT 0,
    Status      CHAR(1)       NOT NULL CONSTRAINT DF_Orders_Status  DEFAULT 'N',
                -- N: chờ khớp, P: khớp một phần, F: khớp hết, C: đã hủy
    CreatedAt   DATETIME2(3)  NOT NULL CONSTRAINT DF_Orders_Created DEFAULT SYSDATETIME(),
    CancelledAt DATETIME2(3)  NULL,
    CONSTRAINT CK_Orders_Side    CHECK (Side IN ('B','S')),
    CONSTRAINT CK_Orders_Qty     CHECK (Quantity > 0 AND Quantity % 100 = 0),
    CONSTRAINT CK_Orders_Matched CHECK (MatchedQty >= 0 AND MatchedQty <= Quantity),
    CONSTRAINT CK_Orders_Status  CHECK (Status IN ('N','P','F','C'))
);

/* Index lọc chỉ chứa lệnh đang chờ khớp => tìm lệnh đối ứng nhanh */
CREATE INDEX IX_Orders_Book
    ON dbo.Orders (Symbol, Side, Price, OrderId)
    INCLUDE (AccountId, Quantity, MatchedQty)
    WHERE Status IN ('N','P');

CREATE INDEX IX_Orders_Account ON dbo.Orders (AccountId, OrderId DESC);

/* Kết quả khớp lệnh */
CREATE TABLE dbo.Trades (
    TradeId     BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Trades PRIMARY KEY,
    Symbol      VARCHAR(10)   NOT NULL CONSTRAINT FK_Trades_Stock REFERENCES dbo.Stocks(Symbol),
    BuyOrderId  BIGINT        NOT NULL CONSTRAINT FK_Trades_Buy   REFERENCES dbo.Orders(OrderId),
    SellOrderId BIGINT        NOT NULL CONSTRAINT FK_Trades_Sell  REFERENCES dbo.Orders(OrderId),
    Price       DECIMAL(18,0) NOT NULL,
    Quantity    INT           NOT NULL CONSTRAINT CK_Trades_Qty CHECK (Quantity > 0),
    TradeTime   DATETIME2(3)  NOT NULL CONSTRAINT DF_Trades_Time DEFAULT SYSDATETIME()
);
CREATE INDEX IX_Trades_Symbol_Time ON dbo.Trades (Symbol, TradeTime) INCLUDE (Price, Quantity);

/* Lịch sử biến động tiền */
CREATE TABLE dbo.CashTransactions (
    TxnId      BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_CashTransactions PRIMARY KEY,
    AccountId  INT           NOT NULL CONSTRAINT FK_Cash_Account REFERENCES dbo.Accounts(AccountId),
    Amount     DECIMAL(18,0) NOT NULL,          -- dương: tiền vào, âm: tiền ra
    TxnType    VARCHAR(10)   NOT NULL,
    RefTradeId BIGINT        NULL CONSTRAINT FK_Cash_Trade REFERENCES dbo.Trades(TradeId),
    Note       NVARCHAR(200) NULL,
    CreatedAt  DATETIME2(3)  NOT NULL CONSTRAINT DF_Cash_Created DEFAULT SYSDATETIME(),
    CONSTRAINT CK_Cash_Type CHECK (TxnType IN ('DEPOSIT','WITHDRAW','BUY','SELL'))
);
CREATE INDEX IX_Cash_Account ON dbo.CashTransactions (AccountId, TxnId DESC);
GO

/* Trigger: nội dung lệnh đã đặt không được sửa, chỉ được hủy */
CREATE OR ALTER TRIGGER dbo.trg_Orders_Immutable ON dbo.Orders
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF UPDATE(AccountId) OR UPDATE(Symbol) OR UPDATE(Side) OR UPDATE(Price) OR UPDATE(Quantity)
        THROW 50020, N'Không được sửa nội dung lệnh đã đặt. Hãy hủy lệnh và đặt lệnh mới.', 1;
END
GO
