/* =========================================================
   StockTrade (Oracle) - 03_seed.sql : Dữ liệu mẫu
   Chạy sau 01_schema.sql và 02_packages.sql
   ========================================================= */
SET SERVEROUTPUT ON

/* Trần/sàn: HOSE ±7%, HNX ±10%, làm tròn bước giá 100đ */
INSERT INTO stocks (symbol, company_name, exchange, ref_price, ceiling_price, floor_price)
SELECT symbol, company_name, exchange, ref_price,
       FLOOR(ref_price * (1 + band) / 100) * 100,
       CEIL(ref_price * (1 - band) / 100) * 100
FROM (
    SELECT 'FPT' symbol, 'CTCP FPT' company_name,                          'HOSE' exchange, 120000 ref_price, 0.07 band FROM dual UNION ALL
    SELECT 'VNM', 'CTCP Sữa Việt Nam',                                     'HOSE',  62000, 0.07 FROM dual UNION ALL
    SELECT 'HPG', 'CTCP Tập đoàn Hòa Phát',                                'HOSE',  26500, 0.07 FROM dual UNION ALL
    SELECT 'VCB', 'NH TMCP Ngoại thương Việt Nam',                         'HOSE',  92000, 0.07 FROM dual UNION ALL
    SELECT 'MWG', 'CTCP Đầu tư Thế Giới Di Động',                          'HOSE',  58000, 0.07 FROM dual UNION ALL
    SELECT 'SSI', 'CTCP Chứng khoán SSI',                                  'HOSE',  31500, 0.07 FROM dual UNION ALL
    SELECT 'SHS', 'CTCP Chứng khoán Sài Gòn - Hà Nội',                     'HNX',   15000, 0.10 FROM dual
);
COMMIT;

DECLARE
    v_an    NUMBER;
    v_binh  NUMBER;
    v_cuong NUMBER;
    v_order NUMBER;
BEGIN
    pkg_cash.create_account('Nguyễn Văn An',  '001201000001', '0912000001', v_an);
    pkg_cash.create_account('Trần Thị Bình', '001201000002', '0912000002', v_binh);
    pkg_cash.create_account('Lê Minh Cường', '001201000003', '0912000003', v_cuong);

    pkg_cash.deposit(v_an,     500000000, 'Nạp tiền ban đầu');
    pkg_cash.deposit(v_binh,   300000000, 'Nạp tiền ban đầu');
    pkg_cash.deposit(v_cuong, 1000000000, 'Nạp tiền ban đầu');

    -- Chứng khoán đã lưu ký sẵn
    INSERT INTO portfolio (account_id, symbol, quantity) VALUES (v_an,    'FPT', 2000);
    INSERT INTO portfolio (account_id, symbol, quantity) VALUES (v_an,    'VNM', 1000);
    INSERT INTO portfolio (account_id, symbol, quantity) VALUES (v_binh,  'HPG', 5000);
    INSERT INTO portfolio (account_id, symbol, quantity) VALUES (v_cuong, 'FPT', 1000);
    INSERT INTO portfolio (account_id, symbol, quantity) VALUES (v_cuong, 'SSI', 3000);
    COMMIT;

    -- Một số lệnh chờ trong sổ lệnh
    pkg_order.place_order(v_cuong, 'FPT', 'S', 121000,  500, v_order);
    pkg_order.place_order(v_cuong, 'FPT', 'S', 120500,  300, v_order);
    pkg_order.place_order(v_an,    'HPG', 'B',  26000, 2000, v_order);
    pkg_order.place_order(v_binh,  'HPG', 'S',  26800, 1000, v_order);

    DBMS_OUTPUT.PUT_LINE('Seed xong.');
END;
/

SELECT * FROM vw_account_summary ORDER BY account_id;
