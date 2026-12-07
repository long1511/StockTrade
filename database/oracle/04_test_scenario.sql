/* =========================================================
   StockTrade (Oracle) - 04_test_scenario.sql
   Kịch bản kiểm thử. Chạy ngay sau 03_seed.sql bằng SQL Developer (F5) hoặc SQL*Plus.
   ========================================================= */
SET SERVEROUTPUT ON
VARIABLE rc REFCURSOR

PROMPT --- TC1: Bình mua 600 FPT giá 121.000 ---
PROMPT Kỳ vọng: khớp 300 @120.500 (giá bán thấp hơn ưu tiên trước) + 300 @121.000
DECLARE
    v_order NUMBER;
BEGIN
    pkg_order.place_order(pkg_cash.get_account_id('001201000002'), 'FPT', 'B', 121000, 600, v_order);
    DBMS_OUTPUT.PUT_LINE('Đặt lệnh số ' || v_order);
END;
/
BEGIN :rc := pkg_report.account_trades(pkg_cash.get_account_id('001201000002')); END;
/
PRINT rc

PROMPT Lệnh 500 @121.000 của Cường phải ở trạng thái Khớp một phần (300)
BEGIN :rc := pkg_report.account_orders(pkg_cash.get_account_id('001201000003')); END;
/
PRINT rc

PROMPT --- TC2: Cường hủy phần còn lại (200 FPT) => giải tỏa hold_qty ---
DECLARE
    v_cuong NUMBER := pkg_cash.get_account_id('001201000003');
    v_order NUMBER;
BEGIN
    SELECT order_id INTO v_order
    FROM orders
    WHERE account_id = v_cuong AND symbol = 'FPT' AND status = 'P';

    pkg_order.cancel_order(v_order, v_cuong);
    DBMS_OUTPUT.PUT_LINE('Đã hủy lệnh ' || v_order);
END;
/
BEGIN :rc := pkg_report.portfolio(pkg_cash.get_account_id('001201000003')); END;
/
PRINT rc

PROMPT --- TC3: Các trường hợp lỗi phải bị chặn ---
DECLARE
    v_binh  NUMBER := pkg_cash.get_account_id('001201000002');
    v_order NUMBER;

    PROCEDURE expect_error(p_case VARCHAR2, p_symbol VARCHAR2, p_side VARCHAR2,
                           p_price NUMBER, p_qty NUMBER) IS
        v_dummy NUMBER;
    BEGIN
        pkg_order.place_order(v_binh, p_symbol, p_side, p_price, p_qty, v_dummy);
        DBMS_OUTPUT.PUT_LINE('SAI: ' || p_case || ' không bị chặn!');
    EXCEPTION
        WHEN OTHERS THEN
            DBMS_OUTPUT.PUT_LINE('OK  ' || p_case || ' => ' || SQLERRM);
    END expect_error;
BEGIN
    expect_error('Vượt trần',        'FPT', 'B', 150000,   100);
    expect_error('Lô lẻ',            'FPT', 'B', 120000,   150);
    expect_error('Không đủ sức mua', 'VCB', 'B',  92000, 10000);
    expect_error('Không có CK bán',  'VNM', 'S',  62000,   100);
    expect_error('Mã không tồn tại', 'ABC', 'B',  10000,   100);

    SELECT MAX(order_id) INTO v_order FROM orders;
    BEGIN
        UPDATE orders SET price = 1000 WHERE order_id = v_order;
        DBMS_OUTPUT.PUT_LINE('SAI: trigger không chặn sửa lệnh!');
    EXCEPTION
        WHEN OTHERS THEN
            DBMS_OUTPUT.PUT_LINE('OK  Sửa lệnh => ' || SQLERRM);
    END;
END;
/

PROMPT --- TC4: Kiểm tra toàn vẹn dữ liệu ---
PROMPT Tiền phong tỏa phải bằng tổng giá trị lệnh mua đang chờ
SELECT a.account_no,
       a.hold_cash,
       NVL(SUM(o.price * (o.quantity - o.matched_qty)), 0) AS expected_hold,
       CASE WHEN a.hold_cash = NVL(SUM(o.price * (o.quantity - o.matched_qty)), 0)
            THEN 'OK' ELSE 'SAI' END AS result
FROM accounts a
LEFT JOIN orders o
       ON o.account_id = a.account_id AND o.side = 'B' AND o.status IN ('N','P')
GROUP BY a.account_no, a.hold_cash
ORDER BY a.account_no;

PROMPT KL phong tỏa phải bằng tổng KL lệnh bán đang chờ
SELECT p.account_id, p.symbol, p.hold_qty,
       NVL(SUM(o.quantity - o.matched_qty), 0) AS expected_hold,
       CASE WHEN p.hold_qty = NVL(SUM(o.quantity - o.matched_qty), 0)
            THEN 'OK' ELSE 'SAI' END AS result
FROM portfolio p
LEFT JOIN orders o
       ON o.account_id = p.account_id AND o.symbol = p.symbol
      AND o.side = 'S' AND o.status IN ('N','P')
GROUP BY p.account_id, p.symbol, p.hold_qty
ORDER BY p.account_id, p.symbol;

PROMPT Tổng KL mỗi mã trong hệ thống không đổi sau khi khớp (FPT = 3000)
SELECT symbol, SUM(quantity) AS total_qty FROM portfolio GROUP BY symbol ORDER BY symbol;

BEGIN :rc := pkg_report.market_summary; END;
/
PRINT rc

SELECT * FROM vw_account_summary ORDER BY account_id;
