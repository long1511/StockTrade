using System.Data;
using Microsoft.Data.SqlClient;

namespace StockTrade;

public class MainForm : Form
{
    // Thanh chọn tài khoản dùng chung cho các tab
    private readonly ComboBox cboAccount = new() { DropDownStyle = ComboBoxStyle.DropDownList, Width = 280 };
    private readonly Label lblBuyingPower = new() { AutoSize = true, Margin = new Padding(16, 7, 0, 0) };

    // Tab Tài khoản
    private readonly DataGridView gridAccounts = NewGrid();
    private readonly TextBox txtName = new() { Width = 180 };
    private readonly TextBox txtIdNo = new() { Width = 120 };
    private readonly TextBox txtPhone = new() { Width = 110 };
    private readonly NumericUpDown numAmount = new()
    {
        Maximum = 100_000_000_000, Increment = 1_000_000, ThousandsSeparator = true, Width = 150
    };

    // Tab Đặt lệnh
    private readonly ComboBox cboSymbol = new() { DropDownStyle = ComboBoxStyle.DropDownList, Width = 90 };
    private readonly Label lblPriceInfo = new() { AutoSize = true, ForeColor = Color.DimGray, Margin = new Padding(8, 7, 0, 0) };
    private readonly RadioButton rdoBuy = new() { Text = "Mua", Checked = true, AutoSize = true, ForeColor = Color.Green };
    private readonly RadioButton rdoSell = new() { Text = "Bán", AutoSize = true, ForeColor = Color.Firebrick };
    private readonly NumericUpDown numPrice = new() { Maximum = 10_000_000, Increment = 100, ThousandsSeparator = true, Width = 110 };
    private readonly NumericUpDown numQty = new()
    {
        Minimum = 100, Maximum = 10_000_000, Increment = 100, Value = 100, ThousandsSeparator = true, Width = 100
    };
    private readonly DataGridView gridBids = NewGrid();
    private readonly DataGridView gridAsks = NewGrid();

    // Các tab tra cứu
    private readonly DataGridView gridOrders = NewGrid();
    private readonly DataGridView gridPortfolio = NewGrid();
    private readonly DataGridView gridTrades = NewGrid();
    private readonly DataGridView gridCash = NewGrid();
    private readonly DataGridView gridMarket = NewGrid();

    public MainForm()
    {
        Text = "StockTrade – Mini hệ thống giao dịch chứng khoán";
        Size = new Size(1150, 720);
        StartPosition = FormStartPosition.CenterScreen;
        Font = new Font("Segoe UI", 9.5f);

        var btnRefresh = new Button { Text = "Làm mới", AutoSize = true };
        btnRefresh.Click += (_, _) => RefreshAll();

        var top = new FlowLayoutPanel { Dock = DockStyle.Top, Height = 42, Padding = new Padding(8, 8, 8, 0) };
        top.Controls.AddRange(new Control[] { Lbl("Tài khoản:"), cboAccount, btnRefresh, lblBuyingPower });

        var tabs = new TabControl { Dock = DockStyle.Fill };
        tabs.TabPages.Add(BuildOrderTab());
        tabs.TabPages.Add(BuildOrdersTab());
        tabs.TabPages.Add(SimpleTab("Danh mục", gridPortfolio));
        tabs.TabPages.Add(SimpleTab("Lịch sử khớp", gridTrades));
        tabs.TabPages.Add(SimpleTab("Sao kê tiền", gridCash));
        tabs.TabPages.Add(SimpleTab("Thống kê thị trường", gridMarket));
        tabs.TabPages.Add(BuildAccountsTab());

        Controls.Add(tabs);
        Controls.Add(top);

        Load += (_, _) => Run(() =>
        {
            LoadSymbols();
            LoadAccounts();
            cboAccount.SelectedIndexChanged += (_, _) => RefreshAccountData();
            cboSymbol.SelectedIndexChanged += (_, _) => OnSymbolChanged();
            OnSymbolChanged();
            RefreshAll();
        });
    }

    private int? SelectedAccount => cboAccount.SelectedValue is int id ? id : null;

    // ---------------------------------------------------------------- Tabs

    private TabPage BuildOrderTab()
    {
        var page = new TabPage("Đặt lệnh");

        var btnPlace = new Button { Text = "Đặt lệnh", AutoSize = true, BackColor = Color.SteelBlue, ForeColor = Color.White };
        btnPlace.Click += (_, _) => Run(PlaceOrder);

        var sidePanel = new FlowLayoutPanel { AutoSize = true, Margin = new Padding(8, 3, 8, 0) };
        sidePanel.Controls.AddRange(new Control[] { rdoBuy, rdoSell });

        var form = new FlowLayoutPanel { Dock = DockStyle.Top, Height = 80, Padding = new Padding(6) };
        form.Controls.AddRange(new Control[]
        {
            Lbl("Mã CK"), cboSymbol, lblPriceInfo
        });
        form.SetFlowBreak(lblPriceInfo, true);
        form.Controls.AddRange(new Control[]
        {
            sidePanel, Lbl("Giá"), numPrice, Lbl("Khối lượng"), numQty, btnPlace
        });

        var book = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1 };
        book.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
        book.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
        book.Controls.Add(Group("Dư mua (giá cao nhất trước)", gridBids), 0, 0);
        book.Controls.Add(Group("Dư bán (giá thấp nhất trước)", gridAsks), 1, 0);

        page.Controls.Add(book);
        page.Controls.Add(form);
        return page;
    }

    private TabPage BuildOrdersTab()
    {
        var page = new TabPage("Sổ lệnh");
        var btnCancel = new Button { Text = "Hủy lệnh đang chọn", AutoSize = true };
        btnCancel.Click += (_, _) => Run(CancelSelectedOrder);

        var bar = new FlowLayoutPanel { Dock = DockStyle.Top, Height = 38, Padding = new Padding(6) };
        bar.Controls.Add(btnCancel);

        page.Controls.Add(gridOrders);
        page.Controls.Add(bar);
        return page;
    }

    private TabPage BuildAccountsTab()
    {
        var page = new TabPage("Quản lý tài khoản");

        var btnCreate = new Button { Text = "Mở tài khoản", AutoSize = true };
        btnCreate.Click += (_, _) => Run(CreateAccount);

        var btnDeposit = new Button { Text = "Nạp tiền", AutoSize = true };
        btnDeposit.Click += (_, _) => Run(() => MoveCash("dbo.sp_Cash_Deposit", "Nạp tiền tại quầy"));

        var btnWithdraw = new Button { Text = "Rút tiền", AutoSize = true };
        btnWithdraw.Click += (_, _) => Run(() => MoveCash("dbo.sp_Cash_Withdraw", "Rút tiền tại quầy"));

        var form = new FlowLayoutPanel { Dock = DockStyle.Top, Height = 80, Padding = new Padding(6) };
        form.Controls.AddRange(new Control[]
        {
            Lbl("Họ tên"), txtName, Lbl("CCCD"), txtIdNo, Lbl("SĐT"), txtPhone, btnCreate
        });
        form.SetFlowBreak(btnCreate, true);
        form.Controls.AddRange(new Control[]
        {
            Lbl("Số tiền (cho tài khoản đang chọn ở trên)"), numAmount, btnDeposit, btnWithdraw
        });

        page.Controls.Add(gridAccounts);
        page.Controls.Add(form);
        return page;
    }

    // ---------------------------------------------------------------- Nghiệp vụ

    private void PlaceOrder()
    {
        if (SelectedAccount is not int accountId)
            throw new InvalidOperationException("Chưa chọn tài khoản.");
        if (cboSymbol.SelectedValue is not string symbol)
            throw new InvalidOperationException("Chưa chọn mã chứng khoán.");

        var orderId = Db.Out("@OrderId", SqlDbType.BigInt);
        Db.Exec("dbo.sp_Order_Place",
            Db.P("@AccountId", accountId),
            Db.P("@Symbol", symbol),
            Db.P("@Side", rdoBuy.Checked ? "B" : "S"),
            Db.P("@Price", numPrice.Value),
            Db.P("@Quantity", (int)numQty.Value),
            orderId);

        var row = Db.Query("SELECT Quantity, MatchedQty FROM dbo.Orders WHERE OrderId = @id",
            Db.P("@id", orderId.Value)).Rows[0];

        RefreshAll();
        MessageBox.Show(
            $"Đặt lệnh thành công. Số hiệu lệnh: {orderId.Value}\n" +
            $"Đã khớp: {row["MatchedQty"]:N0} / {row["Quantity"]:N0}",
            "Thông báo", MessageBoxButtons.OK, MessageBoxIcon.Information);
    }

    private void CancelSelectedOrder()
    {
        if (SelectedAccount is not int accountId || gridOrders.CurrentRow == null)
            throw new InvalidOperationException("Hãy chọn một lệnh trong sổ lệnh.");

        var orderId = Convert.ToInt64(gridOrders.CurrentRow.Cells["Số hiệu lệnh"].Value);
        if (MessageBox.Show($"Hủy lệnh số {orderId}?", "Xác nhận",
                MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes)
            return;

        Db.Exec("dbo.sp_Order_Cancel", Db.P("@OrderId", orderId), Db.P("@AccountId", accountId));
        RefreshAll();
    }

    private void CreateAccount()
    {
        var newId = Db.Out("@AccountId", SqlDbType.Int);
        Db.Exec("dbo.sp_Account_Create",
            Db.P("@FullName", txtName.Text),
            Db.P("@IdNumber", txtIdNo.Text.Trim()),
            Db.P("@Phone", txtPhone.Text),
            newId);

        txtName.Clear(); txtIdNo.Clear(); txtPhone.Clear();
        LoadAccounts((int)newId.Value);
        RefreshAll();
    }

    private void MoveCash(string procName, string note)
    {
        if (SelectedAccount is not int accountId)
            throw new InvalidOperationException("Chưa chọn tài khoản.");

        Db.Exec(procName, Db.P("@AccountId", accountId), Db.P("@Amount", numAmount.Value), Db.P("@Note", note));
        RefreshAll();
    }

    // ---------------------------------------------------------------- Nạp dữ liệu

    private void LoadAccounts(int? selectId = null)
    {
        var table = Db.Query(
            "SELECT AccountId, AccountNo + ' - ' + FullName AS Display FROM dbo.Accounts WHERE Status = 'A' ORDER BY AccountId");
        cboAccount.DisplayMember = "Display";
        cboAccount.ValueMember = "AccountId";
        cboAccount.DataSource = table;
        if (selectId.HasValue) cboAccount.SelectedValue = selectId.Value;
    }

    private void LoadSymbols()
    {
        var table = Db.Query(
            "SELECT Symbol, CompanyName, RefPrice, CeilingPrice, FloorPrice FROM dbo.Stocks ORDER BY Symbol");
        cboSymbol.DisplayMember = "Symbol";
        cboSymbol.ValueMember = "Symbol";
        cboSymbol.DataSource = table;
    }

    private void OnSymbolChanged()
    {
        if (cboSymbol.SelectedItem is not DataRowView r) return;
        var refPrice = (decimal)r["RefPrice"];
        numPrice.Value = refPrice;
        lblPriceInfo.Text =
            $"{r["CompanyName"]}   |   Trần {(decimal)r["CeilingPrice"]:N0}   TC {refPrice:N0}   Sàn {(decimal)r["FloorPrice"]:N0}";
        Run(LoadOrderBook);
    }

    private void LoadOrderBook()
    {
        if (cboSymbol.SelectedValue is not string symbol) return;
        gridBids.DataSource = Db.QueryProc("dbo.sp_OrderBook", Db.P("@Symbol", symbol), Db.P("@Side", "B"));
        gridAsks.DataSource = Db.QueryProc("dbo.sp_OrderBook", Db.P("@Symbol", symbol), Db.P("@Side", "S"));
    }

    private void RefreshAccountData()
    {
        if (SelectedAccount is not int id) return;
        Run(() =>
        {
            gridOrders.DataSource = Db.QueryProc("dbo.sp_Report_Orders", Db.P("@AccountId", id));
            gridPortfolio.DataSource = Db.QueryProc("dbo.sp_Report_Portfolio", Db.P("@AccountId", id));
            gridTrades.DataSource = Db.QueryProc("dbo.sp_Report_Trades", Db.P("@AccountId", id));
            gridCash.DataSource = Db.QueryProc("dbo.sp_Report_Cash", Db.P("@AccountId", id));

            var a = Db.Query(
                "SELECT CashBalance, HoldCash, CashBalance - HoldCash AS Available FROM dbo.Accounts WHERE AccountId = @id",
                Db.P("@id", id));
            if (a.Rows.Count == 1)
            {
                var r = a.Rows[0];
                lblBuyingPower.Text =
                    $"Tiền mặt: {(decimal)r["CashBalance"]:N0}   |   Phong tỏa: {(decimal)r["HoldCash"]:N0}   |   Sức mua: {(decimal)r["Available"]:N0}";
            }
        });
    }

    private void RefreshAll()
    {
        Run(() =>
        {
            gridAccounts.DataSource = Db.Query("SELECT * FROM dbo.vw_AccountSummary ORDER BY [ID]");
            gridMarket.DataSource = Db.QueryProc("dbo.sp_Report_Market");
            LoadOrderBook();
        });
        RefreshAccountData();
    }

    // ---------------------------------------------------------------- Tiện ích UI

    private static void Run(Action action)
    {
        try
        {
            action();
        }
        catch (SqlException ex) when (ex.Number >= 50000)
        {
            // Lỗi nghiệp vụ do stored procedure THROW ra
            MessageBox.Show(ex.Message, "Không thực hiện được", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        catch (Exception ex)
        {
            MessageBox.Show(ex.Message, "Lỗi", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }

    private static DataGridView NewGrid()
    {
        var grid = new DataGridView
        {
            Dock = DockStyle.Fill,
            ReadOnly = true,
            AllowUserToAddRows = false,
            AllowUserToDeleteRows = false,
            RowHeadersVisible = false,
            MultiSelect = false,
            SelectionMode = DataGridViewSelectionMode.FullRowSelect,
            AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.Fill,
            BackgroundColor = SystemColors.Window
        };
        grid.DataBindingComplete += (_, _) =>
        {
            foreach (DataGridViewColumn c in grid.Columns)
            {
                var t = c.ValueType;
                if (t != typeof(decimal) && t != typeof(int) && t != typeof(long)) continue;
                c.DefaultCellStyle.Alignment = DataGridViewContentAlignment.MiddleRight;
                if (c.Name == "ID" || c.Name.StartsWith("Số hiệu")) continue;
                c.DefaultCellStyle.Format = c.Name.Contains('%') ? "N2" : "N0";
            }
        };
        return grid;
    }

    private static Label Lbl(string text)
        => new() { Text = text, AutoSize = true, Margin = new Padding(8, 7, 4, 0) };

    private static GroupBox Group(string title, Control content)
    {
        var box = new GroupBox { Text = title, Dock = DockStyle.Fill };
        box.Controls.Add(content);
        return box;
    }

    private static TabPage SimpleTab(string title, Control content)
    {
        var page = new TabPage(title);
        page.Controls.Add(content);
        return page;
    }
}
