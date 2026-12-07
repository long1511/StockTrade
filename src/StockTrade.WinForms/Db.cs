using System.Data;
using Microsoft.Data.SqlClient;

namespace StockTrade;

/// <summary>
/// Lớp truy cập dữ liệu dùng ADO.NET. Mọi nghiệp vụ nằm trong stored procedure,
/// ứng dụng chỉ truyền tham số và hiển thị kết quả.
/// </summary>
public static class Db
{
    // Đổi chuỗi kết nối bằng biến môi trường STOCKTRADE_CONN nếu SQL Server không chạy ở localhost
    public static readonly string ConnectionString =
        Environment.GetEnvironmentVariable("STOCKTRADE_CONN")
        ?? "Server=localhost;Database=StockTrade;Integrated Security=True;TrustServerCertificate=True";

    public static DataTable Query(string sql, params SqlParameter[] parameters)
        => Fill(sql, CommandType.Text, parameters);

    public static DataTable QueryProc(string procName, params SqlParameter[] parameters)
        => Fill(procName, CommandType.StoredProcedure, parameters);

    public static void Exec(string procName, params SqlParameter[] parameters)
    {
        using var conn = new SqlConnection(ConnectionString);
        using var cmd = new SqlCommand(procName, conn) { CommandType = CommandType.StoredProcedure };
        cmd.Parameters.AddRange(parameters);
        conn.Open();
        cmd.ExecuteNonQuery();
    }

    public static SqlParameter P(string name, object value)
        => new(name, value ?? DBNull.Value);

    public static SqlParameter Out(string name, SqlDbType type)
        => new(name, type) { Direction = ParameterDirection.Output };

    private static DataTable Fill(string text, CommandType type, SqlParameter[] parameters)
    {
        using var conn = new SqlConnection(ConnectionString);
        using var cmd = new SqlCommand(text, conn) { CommandType = type };
        cmd.Parameters.AddRange(parameters);
        using var adapter = new SqlDataAdapter(cmd);
        var table = new DataTable();
        adapter.Fill(table);
        return table;
    }
}
