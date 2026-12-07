/* =========================================================
   StockTrade (Oracle 12c+) - 01_schema.sql
   Bảng, sequence, ràng buộc, index, trigger, view
   Chạy bằng user stocktrade trong SQL Developer (F5 - Run Script) hoặc SQL*Plus
   ========================================================= */

/* Xóa đối tượng cũ để có thể chạy lại script */
BEGIN
    FOR t IN (SELECT table_name FROM user_tables
              WHERE table_name IN ('CASH_TRANSACTIONS','TRADES','ORDERS','PORTFOLIO','STOCKS','ACCOUNTS'))
    LOOP
        EXECUTE IMMEDIATE 'DROP TABLE ' || t.table_name || ' CASCADE CONSTRAINTS PURGE';
    END LOOP;
    FOR s IN (SELECT sequence_name FROM user_sequences WHERE sequence_name = 'SEQ_ACCOUNTS')
    LOOP
        EXECUTE IMMEDIATE 'DROP SEQUENCE ' || s.sequence_name;
    END LOOP;
END;
/

CREATE SEQUENCE seq_accounts START WITH 1 INCREMENT BY 1 NOCACHE;

/* Tài khoản nhà đầu tư */
CREATE TABLE accounts (
    account_id   NUMBER(10)          NOT NULL,
    account_no   VARCHAR2(10)        NOT NULL,          -- 058Cxxxxxx, sinh trong pkg_cash.create_account
    full_name    VARCHAR2(100 CHAR)  NOT NULL,
    id_number    VARCHAR2(12)        NOT NULL,
    phone        VARCHAR2(15),
    cash_balance NUMBER(18)          DEFAULT 0 NOT NULL,
    hold_cash    NUMBER(18)          DEFAULT 0 NOT NULL, -- tiền phong tỏa cho lệnh mua chờ khớp
    status       CHAR(1)             DEFAULT 'A' NOT NULL, -- A: hoạt động, L: khóa
    created_at   TIMESTAMP(3)        DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT pk_accounts         PRIMARY KEY (account_id),
    CONSTRAINT uq_accounts_no      UNIQUE (account_no),
    CONSTRAINT uq_accounts_idno    UNIQUE (id_number),
    CONSTRAINT ck_accounts_cash    CHECK (cash_balance >= 0),
    CONSTRAINT ck_accounts_hold    CHECK (hold_cash >= 0 AND hold_cash <= cash_balance),
    CONSTRAINT ck_accounts_status  CHECK (status IN ('A','L'))
);

/* Mã chứng khoán, giá tham chiếu / trần / sàn */
CREATE TABLE stocks (
    symbol        VARCHAR2(10)       NOT NULL,
    company_name  VARCHAR2(200 CHAR) NOT NULL,
    exchange      VARCHAR2(10)       NOT NULL,
    ref_price     NUMBER(18)         NOT NULL,
    ceiling_price NUMBER(18)         NOT NULL,
    floor_price   NUMBER(18)         NOT NULL,
    CONSTRAINT pk_stocks          PRIMARY KEY (symbol),
    CONSTRAINT ck_stocks_exchange CHECK (exchange IN ('HOSE','HNX','UPCOM')),
    CONSTRAINT ck_stocks_band     CHECK (floor_price <= ref_price AND ref_price <= ceiling_price)
);

/* Số dư chứng khoán */
CREATE TABLE portfolio (
    account_id NUMBER(10)   NOT NULL,
    symbol     VARCHAR2(10) NOT NULL,
    quantity   NUMBER(12)   DEFAULT 0 NOT NULL,
    hold_qty   NUMBER(12)   DEFAULT 0 NOT NULL,   -- KL phong tỏa cho lệnh bán chờ khớp
    CONSTRAINT pk_portfolio         PRIMARY KEY (account_id, symbol),
    CONSTRAINT fk_portfolio_account FOREIGN KEY (account_id) REFERENCES accounts (account_id),
    CONSTRAINT fk_portfolio_stock   FOREIGN KEY (symbol)     REFERENCES stocks (symbol),
    CONSTRAINT ck_portfolio_qty     CHECK (quantity >= 0 AND hold_qty >= 0 AND hold_qty <= quantity)
);

/* Sổ lệnh */
CREATE TABLE orders (
    order_id     NUMBER(18) GENERATED ALWAYS AS IDENTITY,  -- tăng dần => ưu tiên thời gian
    account_id   NUMBER(10)   NOT NULL,
    symbol       VARCHAR2(10) NOT NULL,
    side         CHAR(1)      NOT NULL,                    -- B: mua, S: bán
    price        NUMBER(18)   NOT NULL,
    quantity     NUMBER(12)   NOT NULL,
    matched_qty  NUMBER(12)   DEFAULT 0 NOT NULL,
    status       CHAR(1)      DEFAULT 'N' NOT NULL,        -- N chờ, P khớp 1 phần, F khớp hết, C hủy
    created_at   TIMESTAMP(3) DEFAULT SYSTIMESTAMP NOT NULL,
    cancelled_at TIMESTAMP(3),
    CONSTRAINT pk_orders         PRIMARY KEY (order_id),
    CONSTRAINT fk_orders_account FOREIGN KEY (account_id) REFERENCES accounts (account_id),
    CONSTRAINT fk_orders_stock   FOREIGN KEY (symbol)     REFERENCES stocks (symbol),
    CONSTRAINT ck_orders_side    CHECK (side IN ('B','S')),
    CONSTRAINT ck_orders_qty     CHECK (quantity > 0 AND MOD(quantity, 100) = 0),
    CONSTRAINT ck_orders_matched CHECK (matched_qty >= 0 AND matched_qty <= quantity),
    CONSTRAINT ck_orders_status  CHECK (status IN ('N','P','F','C'))
);

/* Oracle không có filtered index như SQL Server => dùng index thường, status đặt trước price */
CREATE INDEX ix_orders_book    ON orders (symbol, side, status, price, order_id);
CREATE INDEX ix_orders_account ON orders (account_id, order_id);

/* Kết quả khớp lệnh */
CREATE TABLE trades (
    trade_id      NUMBER(18) GENERATED ALWAYS AS IDENTITY,
    symbol        VARCHAR2(10) NOT NULL,
    buy_order_id  NUMBER(18)   NOT NULL,
    sell_order_id NUMBER(18)   NOT NULL,
    price         NUMBER(18)   NOT NULL,
    quantity      NUMBER(12)   NOT NULL,
    trade_time    TIMESTAMP(3) DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT pk_trades       PRIMARY KEY (trade_id),
    CONSTRAINT fk_trades_stock FOREIGN KEY (symbol)        REFERENCES stocks (symbol),
    CONSTRAINT fk_trades_buy   FOREIGN KEY (buy_order_id)  REFERENCES orders (order_id),
    CONSTRAINT fk_trades_sell  FOREIGN KEY (sell_order_id) REFERENCES orders (order_id),
    CONSTRAINT ck_trades_qty   CHECK (quantity > 0)
);
CREATE INDEX ix_trades_symbol_time ON trades (symbol, trade_time);
CREATE INDEX ix_trades_buy  ON trades (buy_order_id);
CREATE INDEX ix_trades_sell ON trades (sell_order_id);

/* Lịch sử biến động tiền */
CREATE TABLE cash_transactions (
    txn_id       NUMBER(18) GENERATED ALWAYS AS IDENTITY,
    account_id   NUMBER(10)         NOT NULL,
    amount       NUMBER(18)         NOT NULL,       -- dương: tiền vào, âm: tiền ra
    txn_type     VARCHAR2(10)       NOT NULL,
    ref_trade_id NUMBER(18),
    note         VARCHAR2(200 CHAR),
    created_at   TIMESTAMP(3)       DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT pk_cash_transactions PRIMARY KEY (txn_id),
    CONSTRAINT fk_cash_account FOREIGN KEY (account_id)   REFERENCES accounts (account_id),
    CONSTRAINT fk_cash_trade   FOREIGN KEY (ref_trade_id) REFERENCES trades (trade_id),
    CONSTRAINT ck_cash_type    CHECK (txn_type IN ('DEPOSIT','WITHDRAW','BUY','SELL'))
);
CREATE INDEX ix_cash_account ON cash_transactions (account_id, txn_id);

/* Trigger: nội dung lệnh đã đặt không được sửa, chỉ được hủy */
CREATE OR REPLACE TRIGGER trg_orders_immutable
BEFORE UPDATE OF account_id, symbol, side, price, quantity ON orders
FOR EACH ROW
BEGIN
    RAISE_APPLICATION_ERROR(-20020,
        'Không được sửa nội dung lệnh đã đặt. Hãy hủy lệnh và đặt lệnh mới.');
END;
/

/* View tổng hợp tài sản */
CREATE OR REPLACE VIEW vw_account_summary AS
SELECT a.account_id,
       a.account_no,
       a.full_name,
       a.id_number,
       a.phone,
       a.cash_balance,
       a.hold_cash,
       a.cash_balance - a.hold_cash                AS buying_power,
       NVL(m.market_value, 0)                      AS market_value,
       a.cash_balance + NVL(m.market_value, 0)     AS total_assets
FROM accounts a
LEFT JOIN (
    SELECT p.account_id, SUM(p.quantity * s.ref_price) AS market_value
    FROM portfolio p
    JOIN stocks s ON s.symbol = p.symbol
    GROUP BY p.account_id
) m ON m.account_id = a.account_id;
