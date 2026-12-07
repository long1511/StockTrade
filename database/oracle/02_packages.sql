/* =========================================================
   StockTrade (Oracle) - 02_packages.sql
   PKG_CASH   : mở tài khoản, nạp / rút tiền
   PKG_ORDER  : đặt lệnh, khớp lệnh, hủy lệnh
   PKG_REPORT : các hàm tra cứu trả về SYS_REFCURSOR

   Quy ước transaction: các thủ tục public tự COMMIT khi thành công;
   khi lỗi thì ROLLBACK TO SAVEPOINT và RAISE lại cho tầng gọi.
   Mã lỗi nghiệp vụ: -20001 .. -20099 (RAISE_APPLICATION_ERROR)
   ========================================================= */

/* =========================== PKG_CASH =========================== */
CREATE OR REPLACE PACKAGE pkg_cash AS
    PROCEDURE create_account(
        p_full_name  IN  accounts.full_name%TYPE,
        p_id_number  IN  accounts.id_number%TYPE,
        p_phone      IN  accounts.phone%TYPE,
        o_account_id OUT accounts.account_id%TYPE);

    PROCEDURE deposit (p_account_id IN NUMBER, p_amount IN NUMBER, p_note IN VARCHAR2 DEFAULT NULL);
    PROCEDURE withdraw(p_account_id IN NUMBER, p_amount IN NUMBER, p_note IN VARCHAR2 DEFAULT NULL);

    FUNCTION get_account_id(p_id_number IN VARCHAR2) RETURN NUMBER;
END pkg_cash;
/

CREATE OR REPLACE PACKAGE BODY pkg_cash AS

    PROCEDURE create_account(
        p_full_name  IN  accounts.full_name%TYPE,
        p_id_number  IN  accounts.id_number%TYPE,
        p_phone      IN  accounts.phone%TYPE,
        o_account_id OUT accounts.account_id%TYPE)
    IS
        v_name accounts.full_name%TYPE := TRIM(p_full_name);
        v_cnt  PLS_INTEGER;
    BEGIN
        SAVEPOINT sp_create_account;

        IF v_name IS NULL THEN
            RAISE_APPLICATION_ERROR(-20011, 'Họ tên không được để trống.');
        END IF;
        IF p_id_number IS NULL OR LENGTH(p_id_number) NOT IN (9, 12)
           OR NOT REGEXP_LIKE(p_id_number, '^[0-9]+$') THEN
            RAISE_APPLICATION_ERROR(-20012, 'Số CMND/CCCD phải gồm 9 hoặc 12 chữ số.');
        END IF;

        SELECT COUNT(*) INTO v_cnt FROM accounts WHERE id_number = p_id_number;
        IF v_cnt > 0 THEN
            RAISE_APPLICATION_ERROR(-20013, 'Số CMND/CCCD đã được dùng để mở tài khoản.');
        END IF;

        o_account_id := seq_accounts.NEXTVAL;

        INSERT INTO accounts (account_id, account_no, full_name, id_number, phone)
        VALUES (o_account_id, '058C' || LPAD(o_account_id, 6, '0'), v_name, p_id_number, TRIM(p_phone));

        COMMIT;
    EXCEPTION
        WHEN OTHERS THEN
            ROLLBACK TO sp_create_account;
            RAISE;
    END create_account;

    PROCEDURE deposit(p_account_id IN NUMBER, p_amount IN NUMBER, p_note IN VARCHAR2 DEFAULT NULL) IS
    BEGIN
        SAVEPOINT sp_deposit;

        IF p_amount IS NULL OR p_amount <= 0 THEN
            RAISE_APPLICATION_ERROR(-20021, 'Số tiền nạp phải lớn hơn 0.');
        END IF;

        UPDATE accounts
        SET cash_balance = cash_balance + p_amount
        WHERE account_id = p_account_id AND status = 'A';

        IF SQL%ROWCOUNT = 0 THEN
            RAISE_APPLICATION_ERROR(-20006, 'Tài khoản không tồn tại hoặc đang bị khóa.');
        END IF;

        INSERT INTO cash_transactions (account_id, amount, txn_type, note)
        VALUES (p_account_id, p_amount, 'DEPOSIT', NVL(p_note, 'Nạp tiền'));

        COMMIT;
    EXCEPTION
        WHEN OTHERS THEN
            ROLLBACK TO sp_deposit;
            RAISE;
    END deposit;

    PROCEDURE withdraw(p_account_id IN NUMBER, p_amount IN NUMBER, p_note IN VARCHAR2 DEFAULT NULL) IS
    BEGIN
        SAVEPOINT sp_withdraw;

        IF p_amount IS NULL OR p_amount <= 0 THEN
            RAISE_APPLICATION_ERROR(-20022, 'Số tiền rút phải lớn hơn 0.');
        END IF;

        -- Chỉ rút được phần không bị phong tỏa
        UPDATE accounts
        SET cash_balance = cash_balance - p_amount
        WHERE account_id = p_account_id
          AND status = 'A'
          AND cash_balance - hold_cash >= p_amount;

        IF SQL%ROWCOUNT = 0 THEN
            RAISE_APPLICATION_ERROR(-20023, 'Tài khoản không hợp lệ hoặc số dư khả dụng không đủ.');
        END IF;

        INSERT INTO cash_transactions (account_id, amount, txn_type, note)
        VALUES (p_account_id, -p_amount, 'WITHDRAW', NVL(p_note, 'Rút tiền'));

        COMMIT;
    EXCEPTION
        WHEN OTHERS THEN
            ROLLBACK TO sp_withdraw;
            RAISE;
    END withdraw;

    FUNCTION get_account_id(p_id_number IN VARCHAR2) RETURN NUMBER IS
        v_id accounts.account_id%TYPE;
    BEGIN
        SELECT account_id INTO v_id FROM accounts WHERE id_number = p_id_number;
        RETURN v_id;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RETURN NULL;
    END get_account_id;

END pkg_cash;
/

/* =========================== PKG_ORDER =========================== */
CREATE OR REPLACE PACKAGE pkg_order AS
    PROCEDURE place_order(
        p_account_id IN  NUMBER,
        p_symbol     IN  VARCHAR2,
        p_side       IN  VARCHAR2,
        p_price      IN  NUMBER,
        p_quantity   IN  NUMBER,
        o_order_id   OUT NUMBER);

    PROCEDURE cancel_order(p_order_id IN NUMBER, p_account_id IN NUMBER);
END pkg_order;
/

CREATE OR REPLACE PACKAGE BODY pkg_order AS

    /* Lệnh đối ứng: mua gặp bán giá thấp nhất, bán gặp mua giá cao nhất;
       cùng giá thì lệnh vào trước (order_id nhỏ hơn) khớp trước.
       FOR UPDATE khóa các lệnh ứng viên để phiên khác không khớp trùng. */
    CURSOR c_opposite(p_symbol VARCHAR2, p_side VARCHAR2, p_price NUMBER, p_account_id NUMBER) IS
        SELECT order_id, account_id, price, quantity - matched_qty AS remain_qty
        FROM orders
        WHERE symbol = p_symbol
          AND status IN ('N','P')
          AND side <> p_side
          AND account_id <> p_account_id          -- không tự khớp với chính mình
          AND (   (p_side = 'B' AND price <= p_price)
               OR (p_side = 'S' AND price >= p_price))
        ORDER BY CASE WHEN p_side = 'B' THEN price END ASC,
                 CASE WHEN p_side = 'S' THEN price END DESC,
                 order_id
        FOR UPDATE;

    /* Khớp lệnh liên tục cho một lệnh vừa vào sổ. Không COMMIT: chạy trong transaction của place_order */
    PROCEDURE match_order(p_order_id IN NUMBER) IS
        v_ord       orders%ROWTYPE;
        v_remain    NUMBER;
        v_qty       NUMBER;
        v_value     NUMBER;
        v_trade_id  trades.trade_id%TYPE;
        v_buy_id    NUMBER;
        v_sell_id   NUMBER;
        v_buy_acc   NUMBER;
        v_sell_acc  NUMBER;
        v_buy_limit NUMBER;
    BEGIN
        BEGIN
            SELECT * INTO v_ord
            FROM orders
            WHERE order_id = p_order_id AND status IN ('N','P')
            FOR UPDATE;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN RETURN;
        END;

        v_remain := v_ord.quantity - v_ord.matched_qty;

        FOR r IN c_opposite(v_ord.symbol, v_ord.side, v_ord.price, v_ord.account_id) LOOP
            EXIT WHEN v_remain <= 0;

            v_qty   := LEAST(v_remain, r.remain_qty);
            v_value := r.price * v_qty;                    -- giá khớp = giá lệnh chờ trong sổ

            IF v_ord.side = 'B' THEN
                v_buy_id  := v_ord.order_id;   v_sell_id  := r.order_id;
                v_buy_acc := v_ord.account_id; v_sell_acc := r.account_id;
                v_buy_limit := v_ord.price;
            ELSE
                v_buy_id  := r.order_id;       v_sell_id  := v_ord.order_id;
                v_buy_acc := r.account_id;     v_sell_acc := v_ord.account_id;
                v_buy_limit := r.price;
            END IF;

            -- 1. Khối lượng khớp và trạng thái 2 lệnh
            UPDATE orders
            SET matched_qty = matched_qty + v_qty,
                status      = CASE WHEN matched_qty + v_qty = quantity THEN 'F' ELSE 'P' END
            WHERE order_id IN (v_buy_id, v_sell_id);

            -- 2. Ghi nhận kết quả khớp
            INSERT INTO trades (symbol, buy_order_id, sell_order_id, price, quantity)
            VALUES (v_ord.symbol, v_buy_id, v_sell_id, r.price, v_qty)
            RETURNING trade_id INTO v_trade_id;

            -- 3. Bên mua: giải tỏa theo giá đặt, trừ tiền theo giá khớp
            UPDATE accounts
            SET hold_cash    = hold_cash - v_buy_limit * v_qty,
                cash_balance = cash_balance - v_value
            WHERE account_id = v_buy_acc;

            -- 4. Bên bán: cộng tiền, trừ chứng khoán đã phong tỏa
            UPDATE accounts
            SET cash_balance = cash_balance + v_value
            WHERE account_id = v_sell_acc;

            UPDATE portfolio
            SET quantity = quantity - v_qty,
                hold_qty = hold_qty - v_qty
            WHERE account_id = v_sell_acc AND symbol = v_ord.symbol;

            -- 5. Bên mua: cộng chứng khoán (chưa có thì thêm dòng)
            MERGE INTO portfolio p
            USING (SELECT v_buy_acc AS account_id, v_ord.symbol AS symbol FROM dual) s
               ON (p.account_id = s.account_id AND p.symbol = s.symbol)
            WHEN MATCHED THEN
                UPDATE SET p.quantity = p.quantity + v_qty
            WHEN NOT MATCHED THEN
                INSERT (account_id, symbol, quantity, hold_qty)
                VALUES (s.account_id, s.symbol, v_qty, 0);

            -- 6. Lịch sử tiền
            INSERT INTO cash_transactions (account_id, amount, txn_type, ref_trade_id, note)
            VALUES (v_buy_acc, -v_value, 'BUY', v_trade_id,
                    'Mua ' || v_qty || ' ' || v_ord.symbol || ' giá ' || r.price);

            INSERT INTO cash_transactions (account_id, amount, txn_type, ref_trade_id, note)
            VALUES (v_sell_acc, v_value, 'SELL', v_trade_id,
                    'Bán ' || v_qty || ' ' || v_ord.symbol || ' giá ' || r.price);

            v_remain := v_remain - v_qty;
        END LOOP;
    END match_order;

    PROCEDURE place_order(
        p_account_id IN  NUMBER,
        p_symbol     IN  VARCHAR2,
        p_side       IN  VARCHAR2,
        p_price      IN  NUMBER,
        p_quantity   IN  NUMBER,
        o_order_id   OUT NUMBER)
    IS
        v_floor    stocks.floor_price%TYPE;
        v_ceiling  stocks.ceiling_price%TYPE;
        v_status   accounts.status%TYPE;
        v_cash     accounts.cash_balance%TYPE;
        v_hold     accounts.hold_cash%TYPE;
        v_qty      portfolio.quantity%TYPE;
        v_hold_qty portfolio.hold_qty%TYPE;
    BEGIN
        SAVEPOINT sp_place_order;

        IF p_side IS NULL OR p_side NOT IN ('B','S') THEN
            RAISE_APPLICATION_ERROR(-20001, 'Chiều lệnh không hợp lệ (B: mua, S: bán).');
        END IF;
        IF p_quantity IS NULL OR p_quantity <= 0 OR MOD(p_quantity, 100) <> 0 THEN
            RAISE_APPLICATION_ERROR(-20002, 'Khối lượng phải là bội số của 100 (lô chẵn).');
        END IF;

        BEGIN
            SELECT floor_price, ceiling_price INTO v_floor, v_ceiling
            FROM stocks WHERE symbol = p_symbol;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20003, 'Mã chứng khoán không tồn tại.');
        END;

        IF p_price IS NULL OR p_price < v_floor OR p_price > v_ceiling THEN
            RAISE_APPLICATION_ERROR(-20004, 'Giá đặt nằm ngoài biên độ trần/sàn.');
        END IF;
        IF MOD(p_price, 100) <> 0 THEN
            RAISE_APPLICATION_ERROR(-20005, 'Giá đặt phải là bội số của 100 đồng.');
        END IF;

        -- Khóa dòng tài khoản để các lệnh đồng thời của cùng tài khoản xếp hàng
        BEGIN
            SELECT status, cash_balance, hold_cash INTO v_status, v_cash, v_hold
            FROM accounts WHERE account_id = p_account_id
            FOR UPDATE;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN v_status := NULL;
        END;

        IF v_status IS NULL OR v_status <> 'A' THEN
            RAISE_APPLICATION_ERROR(-20006, 'Tài khoản không tồn tại hoặc đang bị khóa.');
        END IF;

        IF p_side = 'B' THEN
            IF v_cash - v_hold < p_price * p_quantity THEN
                RAISE_APPLICATION_ERROR(-20007, 'Sức mua không đủ để đặt lệnh.');
            END IF;

            UPDATE accounts
            SET hold_cash = hold_cash + p_price * p_quantity
            WHERE account_id = p_account_id;
        ELSE
            BEGIN
                SELECT quantity, hold_qty INTO v_qty, v_hold_qty
                FROM portfolio
                WHERE account_id = p_account_id AND symbol = p_symbol
                FOR UPDATE;
            EXCEPTION
                WHEN NO_DATA_FOUND THEN v_qty := 0; v_hold_qty := 0;
            END;

            IF v_qty - v_hold_qty < p_quantity THEN
                RAISE_APPLICATION_ERROR(-20008, 'Không đủ chứng khoán khả dụng để bán.');
            END IF;

            UPDATE portfolio
            SET hold_qty = hold_qty + p_quantity
            WHERE account_id = p_account_id AND symbol = p_symbol;
        END IF;

        INSERT INTO orders (account_id, symbol, side, price, quantity)
        VALUES (p_account_id, p_symbol, p_side, p_price, p_quantity)
        RETURNING order_id INTO o_order_id;

        match_order(o_order_id);

        COMMIT;
    EXCEPTION
        WHEN OTHERS THEN
            ROLLBACK TO sp_place_order;
            RAISE;
    END place_order;

    PROCEDURE cancel_order(p_order_id IN NUMBER, p_account_id IN NUMBER) IS
        v_side   orders.side%TYPE;
        v_symbol orders.symbol%TYPE;
        v_price  orders.price%TYPE;
        v_remain NUMBER;
    BEGIN
        SAVEPOINT sp_cancel_order;

        BEGIN
            SELECT side, symbol, price, quantity - matched_qty
              INTO v_side, v_symbol, v_price, v_remain
            FROM orders
            WHERE order_id = p_order_id
              AND account_id = p_account_id
              AND status IN ('N','P')
            FOR UPDATE;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20010,
                    'Lệnh không tồn tại, không thuộc tài khoản này hoặc đã khớp hết/đã hủy.');
        END;

        UPDATE orders
        SET status = 'C', cancelled_at = SYSTIMESTAMP
        WHERE order_id = p_order_id;

        IF v_side = 'B' THEN
            UPDATE accounts
            SET hold_cash = hold_cash - v_price * v_remain
            WHERE account_id = p_account_id;
        ELSE
            UPDATE portfolio
            SET hold_qty = hold_qty - v_remain
            WHERE account_id = p_account_id AND symbol = v_symbol;
        END IF;

        COMMIT;
    EXCEPTION
        WHEN OTHERS THEN
            ROLLBACK TO sp_cancel_order;
            RAISE;
    END cancel_order;

END pkg_order;
/

/* =========================== PKG_REPORT =========================== */
CREATE OR REPLACE PACKAGE pkg_report AS
    FUNCTION order_book     (p_symbol IN VARCHAR2, p_side IN VARCHAR2) RETURN SYS_REFCURSOR;
    FUNCTION account_orders (p_account_id IN NUMBER) RETURN SYS_REFCURSOR;
    FUNCTION portfolio      (p_account_id IN NUMBER) RETURN SYS_REFCURSOR;
    FUNCTION account_trades (p_account_id IN NUMBER) RETURN SYS_REFCURSOR;
    FUNCTION cash_statement (p_account_id IN NUMBER) RETURN SYS_REFCURSOR;
    FUNCTION market_summary (p_day IN DATE DEFAULT SYSDATE) RETURN SYS_REFCURSOR;
END pkg_report;
/

CREATE OR REPLACE PACKAGE BODY pkg_report AS

    -- 10 mức giá tốt nhất mỗi bên
    FUNCTION order_book(p_symbol IN VARCHAR2, p_side IN VARCHAR2) RETURN SYS_REFCURSOR IS
        rc SYS_REFCURSOR;
    BEGIN
        OPEN rc FOR
            SELECT price, remain_qty, order_count
            FROM (
                SELECT price,
                       SUM(quantity - matched_qty) AS remain_qty,
                       COUNT(*)                    AS order_count
                FROM orders
                WHERE symbol = p_symbol AND side = p_side AND status IN ('N','P')
                GROUP BY price
                ORDER BY CASE WHEN p_side = 'B' THEN price END DESC,
                         CASE WHEN p_side = 'S' THEN price END ASC
            )
            WHERE ROWNUM <= 10;
        RETURN rc;
    END order_book;

    FUNCTION account_orders(p_account_id IN NUMBER) RETURN SYS_REFCURSOR IS
        rc SYS_REFCURSOR;
    BEGIN
        OPEN rc FOR
            SELECT o.order_id,
                   o.created_at,
                   o.symbol,
                   DECODE(o.side, 'B', 'Mua', 'Bán')                    AS side_text,
                   o.price,
                   o.quantity,
                   o.matched_qty,
                   CASE WHEN o.status IN ('N','P') THEN o.quantity - o.matched_qty ELSE 0 END AS remain_qty,
                   DECODE(o.status, 'N', 'Chờ khớp', 'P', 'Khớp một phần',
                                    'F', 'Khớp hết', 'C', 'Đã hủy')      AS status_text
            FROM orders o
            WHERE o.account_id = p_account_id
            ORDER BY o.order_id DESC;
        RETURN rc;
    END account_orders;

    -- Danh mục + giá mua bình quân tính từ lịch sử khớp lệnh mua
    FUNCTION portfolio(p_account_id IN NUMBER) RETURN SYS_REFCURSOR IS
        rc SYS_REFCURSOR;
    BEGIN
        OPEN rc FOR
            SELECT p.symbol,
                   p.quantity,
                   p.hold_qty,
                   p.quantity - p.hold_qty                      AS available_qty,
                   b.avg_price,
                   s.ref_price,
                   p.quantity * s.ref_price                     AS market_value,
                   (s.ref_price - b.avg_price) * p.quantity     AS unrealized_pnl
            FROM portfolio p
            JOIN stocks s ON s.symbol = p.symbol
            LEFT JOIN (
                SELECT o.account_id, t.symbol,
                       ROUND(SUM(t.price * t.quantity) / SUM(t.quantity)) AS avg_price
                FROM trades t
                JOIN orders o ON o.order_id = t.buy_order_id
                GROUP BY o.account_id, t.symbol
            ) b ON b.account_id = p.account_id AND b.symbol = p.symbol
            WHERE p.account_id = p_account_id AND p.quantity > 0
            ORDER BY p.symbol;
        RETURN rc;
    END portfolio;

    FUNCTION account_trades(p_account_id IN NUMBER) RETURN SYS_REFCURSOR IS
        rc SYS_REFCURSOR;
    BEGIN
        OPEN rc FOR
            SELECT t.trade_id,
                   t.trade_time,
                   t.symbol,
                   CASE WHEN ob.account_id = p_account_id THEN 'Mua' ELSE 'Bán' END AS side_text,
                   t.price,
                   t.quantity,
                   t.price * t.quantity AS trade_value
            FROM trades t
            JOIN orders ob ON ob.order_id = t.buy_order_id
            JOIN orders os ON os.order_id = t.sell_order_id
            WHERE ob.account_id = p_account_id OR os.account_id = p_account_id
            ORDER BY t.trade_id DESC;
        RETURN rc;
    END account_trades;

    -- Sao kê có số dư lũy kế (analytic function)
    FUNCTION cash_statement(p_account_id IN NUMBER) RETURN SYS_REFCURSOR IS
        rc SYS_REFCURSOR;
    BEGIN
        OPEN rc FOR
            SELECT txn_id,
                   created_at,
                   txn_type,
                   amount,
                   SUM(amount) OVER (ORDER BY txn_id ROWS UNBOUNDED PRECEDING) AS balance_after,
                   note
            FROM cash_transactions
            WHERE account_id = p_account_id
            ORDER BY txn_id DESC;
        RETURN rc;
    END cash_statement;

    -- Thống kê theo mã trong ngày; giá khớp cuối lấy bằng KEEP (DENSE_RANK LAST ...)
    FUNCTION market_summary(p_day IN DATE DEFAULT SYSDATE) RETURN SYS_REFCURSOR IS
        rc SYS_REFCURSOR;
    BEGIN
        OPEN rc FOR
            SELECT s.symbol,
                   s.exchange,
                   s.ref_price,
                   s.ceiling_price,
                   s.floor_price,
                   t.last_price,
                   ROUND((t.last_price - s.ref_price) * 100 / s.ref_price, 2) AS change_pct,
                   t.high_price,
                   t.low_price,
                   NVL(t.total_qty, 0)   AS total_qty,
                   NVL(t.total_value, 0) AS total_value
            FROM stocks s
            LEFT JOIN (
                SELECT symbol,
                       MAX(price) KEEP (DENSE_RANK LAST ORDER BY trade_id) AS last_price,
                       MAX(price)                 AS high_price,
                       MIN(price)                 AS low_price,
                       SUM(quantity)              AS total_qty,
                       SUM(price * quantity)      AS total_value
                FROM trades
                WHERE trade_time >= TRUNC(p_day) AND trade_time < TRUNC(p_day) + 1
                GROUP BY symbol
            ) t ON t.symbol = s.symbol
            ORDER BY NVL(t.total_value, 0) DESC, s.symbol;
        RETURN rc;
    END market_summary;

END pkg_report;
/

SHOW ERRORS
