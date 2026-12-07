/* =========================================================
   StockTrade (Oracle) - 00_create_user.sql
   Chạy bằng tài khoản SYSTEM (hoặc SYS AS SYSDBA).
   Oracle XE 21c: kết nối vào PDB XEPDB1 trước, hoặc bỏ comment dòng ALTER SESSION.
   ========================================================= */
-- ALTER SESSION SET CONTAINER = XEPDB1;

CREATE USER stocktrade IDENTIFIED BY stocktrade
    DEFAULT TABLESPACE users
    QUOTA UNLIMITED ON users;

GRANT CREATE SESSION, CREATE TABLE, CREATE SEQUENCE, CREATE VIEW,
      CREATE PROCEDURE, CREATE TRIGGER
   TO stocktrade;

-- Sau đó đăng nhập: stocktrade / stocktrade (service XEPDB1) và chạy các file 01 -> 04
