package main

import (
	"bufio"
	"fmt"
	"os"
	"strconv"
	"strings"

	"github.com/charmbracelet/bubbles/table"
	"github.com/charmbracelet/bubbles/textinput"
	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
)

type issueRow struct {
	index  int
	number string
	title  string
}

type model struct {
	table    table.Model
	input    textinput.Model
	issues   []issueRow
	quitting bool
	chosen   string
}

func (m model) Init() tea.Cmd { return textinput.Blink }

func (m model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case tea.KeyMsg:
		switch msg.String() {
		case "ctrl+c", "esc":
			m.quitting = true
			return m, tea.Quit
		case "enter":
			m.chosen = m.resolve()
			return m, tea.Quit
		case "up", "down":
			var cmd tea.Cmd
			m.table, cmd = m.table.Update(msg)
			return m, cmd
		}
	}

	var cmd tea.Cmd
	m.input, cmd = m.input.Update(msg)
	return m, cmd
}

func (m model) resolve() string {
	text := strings.TrimSpace(m.input.Value())
	if text == "" {
		row := m.table.SelectedRow()
		if row != nil {
			return row[1]
		}
		return ""
	}

	clean := strings.TrimPrefix(text, "#")
	n, err := strconv.Atoi(clean)
	if err != nil {
		return ""
	}

	if !strings.HasPrefix(text, "#") && n >= 1 && n <= len(m.issues) {
		return m.issues[n-1].number
	}

	return clean
}

func (m model) View() string {
	if m.quitting && m.chosen == "" {
		return ""
	}

	var b strings.Builder
	b.WriteString(m.table.View())
	b.WriteString("\n\n")
	b.WriteString("  Select: ")
	b.WriteString(m.input.View())
	b.WriteString("\n")
	b.WriteString("  ↑/↓ navigate • enter confirm • type row # or issue #123 • esc quit")
	b.WriteString("\n")
	return b.String()
}

func main() {
	var issues []issueRow
	scanner := bufio.NewScanner(os.Stdin)
	idx := 0
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" {
			continue
		}
		parts := strings.SplitN(line, "\t", 2)
		if len(parts) != 2 {
			continue
		}
		idx++
		issues = append(issues, issueRow{index: idx, number: parts[0], title: parts[1]})
	}

	if len(issues) == 0 {
		fmt.Fprintln(os.Stderr, "No issues provided.")
		os.Exit(1)
	}

	// Open TTY for interactive I/O (stdin is piped with issue data)
	tty, err := os.OpenFile("/dev/tty", os.O_RDWR, 0)
	if err != nil {
		fmt.Fprintln(os.Stderr, "Cannot open terminal:", err)
		os.Exit(1)
	}
	defer tty.Close()

	// Create renderer against the real terminal so colors/styles work
	// (stdout is captured by the calling script, so the default renderer
	// detects a pipe and disables all styling)
	renderer := lipgloss.NewRenderer(tty)

	var rows []table.Row
	for _, iss := range issues {
		rows = append(rows, table.Row{
			strconv.Itoa(iss.index),
			iss.number,
			iss.title,
		})
	}

	maxTitle := len("Title")
	for _, iss := range issues {
		if len(iss.title) > maxTitle {
			maxTitle = len(iss.title)
		}
	}
	if maxTitle > 80 {
		maxTitle = 80
	}

	columns := []table.Column{
		{Title: "Row", Width: 4},
		{Title: "#", Width: 6},
		{Title: "Title", Width: maxTitle},
	}

	t := table.New(
		table.WithColumns(columns),
		table.WithRows(rows),
		table.WithFocused(true),
		table.WithHeight(min(len(rows), 20)),
	)

	s := table.Styles{
		Header: renderer.NewStyle().
			Bold(true).
			Padding(0, 1).
			BorderStyle(lipgloss.NormalBorder()).
			BorderForeground(lipgloss.Color("240")).
			BorderBottom(true),
		Cell: renderer.NewStyle().Padding(0, 1),
		Selected: renderer.NewStyle().
			Bold(true).
			Foreground(lipgloss.Color("0")).
			Background(lipgloss.Color("120")).
			Padding(0, 1),
	}
	t.SetStyles(s)

	ti := textinput.New()
	ti.Placeholder = "row number or #issue"
	ti.Focus()
	ti.CharLimit = 20
	ti.Width = 30

	m := model{table: t, input: ti, issues: issues}

	p := tea.NewProgram(m, tea.WithOutput(tty), tea.WithInput(tty))

	result, err := p.Run()
	if err != nil {
		fmt.Fprintln(os.Stderr, "Error:", err)
		os.Exit(1)
	}

	final := result.(model)
	if final.chosen != "" {
		fmt.Print(final.chosen)
	}
}
