param(
    [string]$ConfigFile = '',
    [switch]$Backups
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ConfigFile) { $ConfigFile = Join-Path $scriptDir 'server-config.ini' }
$launcherVersion = '2.4'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# ---------- гладкие «стеклянные» кнопки и список (без тёмных углов) ----------
if (-not ('PzUI.AeroButton' -as [type])) {
Add-Type -ReferencedAssemblies @('System.Windows.Forms', 'System.Drawing', 'System.Management', 'System.IO.Compression', 'System.IO.Compression.FileSystem') -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.Windows.Forms;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Management;
using System.Net;
using System.Text.RegularExpressions;

namespace PzUI {
  internal static class UiGfx {
    public static Color Mix(Color a, Color b, float t) {
      if (t < 0f) t = 0f;
      if (t > 1f) t = 1f;
      return Color.FromArgb(a.A,
        (int)Math.Round(a.R + (b.R - a.R) * t),
        (int)Math.Round(a.G + (b.G - a.G) * t),
        (int)Math.Round(a.B + (b.B - a.B) * t));
    }
    public static GraphicsPath RoundRect(RectangleF r, float radius) {
      GraphicsPath p = new GraphicsPath();
      float d = radius * 2f;
      if (d > r.Width) d = r.Width;
      if (d > r.Height) d = r.Height;
      if (d <= 0.01f) { p.AddRectangle(r); return p; }
      p.AddArc(r.X, r.Y, d, d, 180, 90);
      p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
      p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
      p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
      p.CloseFigure();
      return p;
    }
  }

  public class AeroButton : Button {
    private Color baseColor = Color.FromArgb(44, 126, 186);
    private int cornerRadius = 0;
    private bool interactive = true;
    private bool hover = false;
    private bool pressed = false;

    public Color BaseColor { get { return baseColor; } set { baseColor = value; Invalidate(); } }
    public int CornerRadius { get { return cornerRadius; } set { if (value < 0) value = 0; cornerRadius = value; Invalidate(); } }
    public bool Interactive { get { return interactive; } set { interactive = value; Invalidate(); } }

    public AeroButton() {
      SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.SupportsTransparentBackColor | ControlStyles.ResizeRedraw, true);
      BackColor = Color.Transparent;
      FlatStyle = FlatStyle.Flat;
      FlatAppearance.BorderSize = 0;
      ForeColor = Color.White;
      Font = new Font("Segoe UI", 9F, FontStyle.Bold);
      Cursor = Cursors.Hand;
      UseVisualStyleBackColor = false;
    }

    protected override void OnPaintBackground(PaintEventArgs e) {
      Graphics g = e.Graphics;
      BackdropPanel bp = null;
      Control c = Parent;
      Control child = this;
      int ox = 0, oy = 0;
      while (c != null) {
        ox += child.Left; oy += child.Top;
        BackdropPanel cand = c as BackdropPanel;
        if (cand != null) { bp = cand; break; }
        child = c; c = c.Parent;
      }
      if (bp != null && bp.FrameBitmap != null) {
        g.InterpolationMode = InterpolationMode.NearestNeighbor;
        g.PixelOffsetMode = PixelOffsetMode.Half;
        g.DrawImage(bp.FrameBitmap, new Rectangle(0, 0, Width, Height), new Rectangle(ox, oy, Width, Height), GraphicsUnit.Pixel);
      } else if (Parent != null) {
        GraphicsState st = g.Save();
        g.TranslateTransform(-Left, -Top);
        using (PaintEventArgs pe = new PaintEventArgs(g, Parent.ClientRectangle)) {
          InvokePaintBackground(Parent, pe);
          InvokePaint(Parent, pe);
        }
        g.Restore(st);
      } else {
        base.OnPaintBackground(e);
      }
    }
    protected override void OnPaint(PaintEventArgs e) {
      Graphics g = e.Graphics;
      OnPaintBackground(e);
      g.SmoothingMode = SmoothingMode.AntiAlias;
      g.PixelOffsetMode = PixelOffsetMode.HighQuality;
      RectangleF r = new RectangleF(0.5f, 0.5f, Width - 1f, Height - 1f);
      if (r.Width <= 1f || r.Height <= 1f) return;
      float rad = cornerRadius > 0 ? Math.Min((float)cornerRadius, r.Height / 2f) : r.Height / 2f;
      Color b = baseColor;
      bool en = Enabled;
      if (!en) b = UiGfx.Mix(b, Color.FromArgb(92, 112, 132), 0.68f);
      float lift = 0f;
      if (en && interactive) {
        if (pressed) lift = -0.10f;
        else if (hover) lift = 0.10f;
      }
      Color top = UiGfx.Mix(b, Color.White, 0.34f + lift);
      Color bottom = UiGfx.Mix(b, Color.Black, 0.26f + (pressed ? 0.08f : 0f));
      using (GraphicsPath path = UiGfx.RoundRect(r, rad)) {
        using (LinearGradientBrush lg = new LinearGradientBrush(r, top, bottom, 90f)) g.FillPath(lg, path);
        g.SetClip(path);
        RectangleF glossR = new RectangleF(1.5f, 1.5f, r.Width - 3f, Math.Max(3f, r.Height * 0.48f));
        using (GraphicsPath gp = UiGfx.RoundRect(glossR, Math.Max(1f, rad - 1f)))
        using (LinearGradientBrush gl = new LinearGradientBrush(glossR, Color.FromArgb(125, 255, 255, 255), Color.FromArgb(10, 255, 255, 255), 90f)) g.FillPath(gl, gp);
        g.ResetClip();
        using (Pen bp = new Pen(Color.FromArgb(en ? 185 : 110, UiGfx.Mix(top, Color.White, 0.40f)), 1.15f)) g.DrawPath(bp, path);
      }
      Color textColor = en ? ForeColor : Color.FromArgb(155, 225, 238, 248);
      if (!string.IsNullOrEmpty(Text)) {
        g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
        using (StringFormat sf = new StringFormat()) {
          sf.Alignment = StringAlignment.Center;
          sf.LineAlignment = StringAlignment.Center;
          sf.Trimming = StringTrimming.EllipsisCharacter;
          sf.FormatFlags = StringFormatFlags.NoWrap;
          RectangleF tr = new RectangleF(8f, (pressed && en) ? 1f : 0f, Math.Max(0f, Width - 16f), Height);
          using (SolidBrush sh = new SolidBrush(Color.FromArgb(colorAlpha(textColor) > 170 ? 80 : 40, 0, 0, 0)))
            g.DrawString(Text, Font, sh, new RectangleF(tr.X, tr.Y + 1f, tr.Width, tr.Height), sf);
          using (SolidBrush br = new SolidBrush(textColor)) g.DrawString(Text, Font, br, tr, sf);
        }
      }
    }

    private static int colorAlpha(Color c) { return c.A; }

    protected override void OnMouseEnter(EventArgs e) { if (interactive) { hover = true; Invalidate(); } base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hover = false; pressed = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseDown(MouseEventArgs e) { if (e.Button == MouseButtons.Left) { pressed = true; Invalidate(); } base.OnMouseDown(e); }
    protected override void OnMouseUp(MouseEventArgs e) { pressed = false; Invalidate(); base.OnMouseUp(e); }
    protected override void OnEnabledChanged(EventArgs e) { if (!Enabled) { hover = false; pressed = false; } Invalidate(); base.OnEnabledChanged(e); }
  }

  public class AeroList : Control {
    private class Row { public string Title; public string Meta; public Color Accent; }
    private List<Row> rows = new List<Row>();
    private int selected = -1;
    private int hover = -1;
    private int top = 0;
    private int rowHeight = 34;
    public string EmptyText { get; set; }
    public event EventHandler SelectionChanged;

    public AeroList() {
      SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.SupportsTransparentBackColor | ControlStyles.Selectable, true);
      BackColor = Color.Transparent;
      Font = new Font("Segoe UI", 9F);
      EmptyText = "Бэкапов пока нет";
      TabStop = true;
    }

    public int Count { get { return rows.Count; } }
    public int SelectedIndex {
      get { return selected; }
      set {
        int v = value;
        if (v >= rows.Count) v = rows.Count - 1;
        if (v < -1) v = -1;
        if (v != selected) {
          selected = v;
          EnsureVisible();
          Invalidate();
          EventHandler h = SelectionChanged;
          if (h != null) h(this, EventArgs.Empty);
        }
      }
    }
    public void Clear() { rows.Clear(); selected = -1; hover = -1; top = 0; Invalidate(); }
    public void Add(string title, string meta, Color accent) { rows.Add(new Row { Title = title, Meta = meta, Accent = accent }); Invalidate(); }

    protected override void OnPaintBackground(PaintEventArgs e) {
      Graphics g = e.Graphics;
      BackdropPanel bp = null;
      Control c = Parent;
      Control child = this;
      int ox = 0, oy = 0;
      while (c != null) {
        ox += child.Left; oy += child.Top;
        BackdropPanel cand = c as BackdropPanel;
        if (cand != null) { bp = cand; break; }
        child = c; c = c.Parent;
      }
      if (bp != null && bp.FrameBitmap != null) {
        g.InterpolationMode = InterpolationMode.NearestNeighbor;
        g.PixelOffsetMode = PixelOffsetMode.Half;
        g.DrawImage(bp.FrameBitmap, new Rectangle(0, 0, Width, Height), new Rectangle(ox, oy, Width, Height), GraphicsUnit.Pixel);
      } else if (Parent != null) {
        GraphicsState st = g.Save();
        g.TranslateTransform(-Left, -Top);
        using (PaintEventArgs pe = new PaintEventArgs(g, Parent.ClientRectangle)) {
          InvokePaintBackground(Parent, pe);
          InvokePaint(Parent, pe);
        }
        g.Restore(st);
      } else {
        base.OnPaintBackground(e);
      }
    }
    private int VisibleRows { get { return Math.Max(1, (Height - 20) / rowHeight); } }

    private void EnsureVisible() {
      if (selected < 0) return;
      int vis = VisibleRows;
      if (selected < top) top = selected;
      if (selected >= top + vis) top = selected - vis + 1;
      if (top < 0) top = 0;
      if (top > Math.Max(0, rows.Count - vis)) top = Math.Max(0, rows.Count - vis);
    }

    protected override void OnPaint(PaintEventArgs e) {
      Graphics g = e.Graphics;
      OnPaintBackground(e);
      g.SmoothingMode = SmoothingMode.AntiAlias;
      g.PixelOffsetMode = PixelOffsetMode.HighQuality;
      RectangleF card = new RectangleF(0.5f, 0.5f, Width - 1f, Height - 1f);
      if (card.Width > 1f && card.Height > 1f) {
        using (GraphicsPath path = UiGfx.RoundRect(card, 14f)) {
          using (LinearGradientBrush lg = new LinearGradientBrush(card, Color.FromArgb(228, 10, 36, 62), Color.FromArgb(236, 5, 22, 42), 90f)) g.FillPath(lg, path);
          g.SetClip(path);
          RectangleF gl = new RectangleF(1f, 1f, card.Width - 2f, Math.Max(4f, card.Height * 0.16f));
          using (LinearGradientBrush b = new LinearGradientBrush(gl, Color.FromArgb(26, 255, 255, 255), Color.FromArgb(0, 255, 255, 255), 90f))
          using (GraphicsPath gp = UiGfx.RoundRect(gl, 12f)) g.FillPath(b, gp);
          g.ResetClip();
          using (Pen bp = new Pen(Color.FromArgb(105, 145, 210, 250), 1.1f)) g.DrawPath(bp, path);
        }
      }
      int pad = 10;
      int innerW = Width - pad * 2;
      if (rows.Count == 0) {
        using (StringFormat sf = new StringFormat()) {
          sf.Alignment = StringAlignment.Center;
          sf.LineAlignment = StringAlignment.Center;
          using (SolidBrush br = new SolidBrush(Color.FromArgb(160, 200, 225, 245)))
            g.DrawString(EmptyText, Font, br, new RectangleF(pad, pad, innerW, Height - pad * 2), sf);
        }
        return;
      }
      int vis = VisibleRows;
      bool needScroll = rows.Count > vis;
      int scrollW = needScroll ? 12 : 0;
      if (top < 0) top = 0;
      if (top > Math.Max(0, rows.Count - vis)) top = Math.Max(0, rows.Count - vis);
      g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
      for (int i = top; i < rows.Count && i < top + vis; i++) {
        RectangleF rr = new RectangleF(pad, pad + (i - top) * rowHeight + 2f, innerW - scrollW, rowHeight - 4f);
        bool sel = (i == selected);
        bool hov = (i == hover) && !sel;
        if (sel || hov) {
          using (GraphicsPath rp = UiGfx.RoundRect(rr, rr.Height / 2f)) {
            Color t = UiGfx.Mix(rows[i].Accent, Color.White, 0.12f);
            using (LinearGradientBrush sb = new LinearGradientBrush(rr,
              sel ? Color.FromArgb(175, t) : Color.FromArgb(28, 255, 255, 255),
              sel ? Color.FromArgb(110, rows[i].Accent) : Color.FromArgb(16, 255, 255, 255), 90f)) g.FillPath(sb, rp);
            using (Pen bp2 = new Pen(sel ? Color.FromArgb(210, UiGfx.Mix(rows[i].Accent, Color.White, 0.50f)) : Color.FromArgb(40, 255, 255, 255), 1f)) g.DrawPath(bp2, rp);
          }
        }
        RectangleF bar = new RectangleF(rr.X + 9f, rr.Y + rr.Height / 2f - 7f, 4f, 14f);
        using (GraphicsPath bp = UiGfx.RoundRect(bar, 2f))
        using (SolidBrush b = new SolidBrush(rows[i].Accent)) g.FillPath(b, bp);
        RectangleF tr = new RectangleF(rr.X + 22f, rr.Y, rr.Width * 0.58f, rr.Height);
        RectangleF mr = new RectangleF(rr.X + rr.Width * 0.58f, rr.Y, rr.Width * 0.42f - 12f, rr.Height);
        using (StringFormat sl = new StringFormat()) {
          sl.Alignment = StringAlignment.Near; sl.LineAlignment = StringAlignment.Center;
          sl.Trimming = StringTrimming.EllipsisCharacter; sl.FormatFlags = StringFormatFlags.NoWrap;
          using (SolidBrush tb = new SolidBrush(sel ? Color.White : Color.FromArgb(232, 240, 252))) g.DrawString(rows[i].Title, Font, tb, tr, sl);
        }
        using (StringFormat sr = new StringFormat()) {
          sr.Alignment = StringAlignment.Far; sr.LineAlignment = StringAlignment.Center;
          sr.Trimming = StringTrimming.EllipsisCharacter; sr.FormatFlags = StringFormatFlags.NoWrap;
          using (SolidBrush mb = new SolidBrush(Color.FromArgb(sel ? 235 : 175, 205, 230, 248))) g.DrawString(rows[i].Meta, Font, mb, mr, sr);
        }
      }
      if (needScroll) {
        int trackH = Height - pad * 2;
        float thumbH = Math.Max(30f, trackH * (float)vis / rows.Count);
        float maxTop = Math.Max(1, rows.Count - vis);
        float thumbY = pad + (trackH - thumbH) * ((float)top / maxTop);
        RectangleF track = new RectangleF(Width - pad - 4f, pad, 4f, trackH);
        using (SolidBrush tb = new SolidBrush(Color.FromArgb(40, 255, 255, 255)))
        using (GraphicsPath tp = UiGfx.RoundRect(track, 2f)) g.FillPath(tb, tp);
        RectangleF thumb = new RectangleF(Width - pad - 4f, thumbY, 4f, thumbH);
        using (SolidBrush tb = new SolidBrush(Color.FromArgb(160, 185, 225, 250)))
        using (GraphicsPath tp = UiGfx.RoundRect(thumb, 2f)) g.FillPath(tb, tp);
      }
    }

    private int IndexAt(Point p) {
      int pad = 10;
      if (p.X < 6 || p.X > Width - 6) return -1;
      int y = p.Y - pad;
      if (y < 0 || y >= Height - pad * 2) return -1;
      int i = top + y / rowHeight;
      if (i >= 0 && i < rows.Count) return i;
      return -1;
    }

    protected override void OnMouseDown(MouseEventArgs e) {
      Focus();
      int i = IndexAt(e.Location);
      if (i >= 0) SelectedIndex = i;
      base.OnMouseDown(e);
    }
    protected override void OnMouseMove(MouseEventArgs e) {
      int i = IndexAt(e.Location);
      if (i != hover) { hover = i; Invalidate(); }
      base.OnMouseMove(e);
    }
    protected override void OnMouseLeave(EventArgs e) { if (hover != -1) { hover = -1; Invalidate(); } base.OnMouseLeave(e); }
    protected override void OnMouseWheel(MouseEventArgs e) {
      int vis = VisibleRows;
      top -= Math.Sign(e.Delta) * 2;
      if (top < 0) top = 0;
      int maxTop = Math.Max(0, rows.Count - vis);
      if (top > maxTop) top = maxTop;
      Invalidate();
      base.OnMouseWheel(e);
    }
    protected override bool IsInputKey(Keys keyData) {
      if (keyData == Keys.Up || keyData == Keys.Down || keyData == Keys.PageUp || keyData == Keys.PageDown || keyData == Keys.Home || keyData == Keys.End) return true;
      return base.IsInputKey(keyData);
    }
    protected override void OnKeyDown(KeyEventArgs e) {
      if (rows.Count > 0) {
        int ni = selected;
        int vis = VisibleRows;
        if (e.KeyCode == Keys.Down) ni = Math.Min(rows.Count - 1, selected + 1);
        else if (e.KeyCode == Keys.Up) ni = Math.Max(0, selected - 1);
        else if (e.KeyCode == Keys.PageDown) ni = Math.Min(rows.Count - 1, selected + vis);
        else if (e.KeyCode == Keys.PageUp) ni = Math.Max(0, selected - vis);
        else if (e.KeyCode == Keys.Home) ni = 0;
        else if (e.KeyCode == Keys.End) ni = rows.Count - 1;
        if (ni != selected) SelectedIndex = ni;
      }
      base.OnKeyDown(e);
    }
    protected override void OnResize(EventArgs e) { EnsureVisible(); Invalidate(); base.OnResize(e); }
  }

  public class BackdropPanel : Panel {
    private Bitmap frameBitmap;
    public Bitmap FrameBitmap { get { return frameBitmap; } set { frameBitmap = value; Invalidate(); } }
    public BackdropPanel() {
      SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.SupportsTransparentBackColor, true);
      BackColor = Color.FromArgb(10, 32, 56);
    }
    protected override void OnPaintBackground(PaintEventArgs e) {
      Graphics g = e.Graphics;
      if (frameBitmap != null) {
        g.InterpolationMode = InterpolationMode.NearestNeighbor;
        g.PixelOffsetMode = PixelOffsetMode.Half;
        g.DrawImage(frameBitmap, new Rectangle(0, 0, Width, Height), new Rectangle(Left, Top, Width, Height), GraphicsUnit.Pixel);
        return;
      }
      int w = Math.Max(1, Width), h = Math.Max(1, Height);
      using (LinearGradientBrush lg = new LinearGradientBrush(new Rectangle(0, 0, w, h), Color.FromArgb(28, 98, 152), Color.FromArgb(8, 30, 54), 90f)) {
        g.FillRectangle(lg, 0, 0, w, h);
      }
    }
    protected override void OnPaint(PaintEventArgs e) { }
  }

  public class FloatLabel : Label {
    public FloatLabel() {
      SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.SupportsTransparentBackColor | ControlStyles.ResizeRedraw, true);
      BackColor = Color.Transparent;
    }
    protected override void OnPaintBackground(PaintEventArgs e) {
      Graphics g = e.Graphics;
      BackdropPanel bp = null;
      Control c = Parent;
      Control child = this;
      int ox = 0, oy = 0;
      while (c != null) {
        ox += child.Left; oy += child.Top;
        BackdropPanel cand = c as BackdropPanel;
        if (cand != null) { bp = cand; break; }
        child = c; c = c.Parent;
      }
      if (bp != null && bp.FrameBitmap != null) {
        g.InterpolationMode = InterpolationMode.NearestNeighbor;
        g.PixelOffsetMode = PixelOffsetMode.Half;
        g.DrawImage(bp.FrameBitmap, new Rectangle(0, 0, Width, Height), new Rectangle(ox, oy, Width, Height), GraphicsUnit.Pixel);
      } else if (Parent != null) {
        GraphicsState st = g.Save();
        g.TranslateTransform(-Left, -Top);
        using (PaintEventArgs pe = new PaintEventArgs(g, Parent.ClientRectangle)) {
          InvokePaintBackground(Parent, pe);
          InvokePaint(Parent, pe);
        }
        g.Restore(st);
      } else {
        base.OnPaintBackground(e);
      }
    }
    protected override void OnPaint(PaintEventArgs e) {
      OnPaintBackground(e);
      base.OnPaint(e);
    }
  }

  public class AeroCheck : Control {
    private bool isChecked = true;
    public event EventHandler CheckedChanged;
    public bool Checked {
      get { return isChecked; }
      set { if (isChecked != value) { isChecked = value; Invalidate(); EventHandler h = CheckedChanged; if (h != null) h(this, EventArgs.Empty); } }
    }
    public AeroCheck() {
      SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.SupportsTransparentBackColor | ControlStyles.ResizeRedraw, true);
      BackColor = Color.Transparent;
      ForeColor = Color.White;
      Font = new Font("Segoe UI", 10F, FontStyle.Bold);
      Cursor = Cursors.Hand;
    }
    protected override void OnPaintBackground(PaintEventArgs e) {
      Graphics g = e.Graphics;
      BackdropPanel bp = null;
      Control c = Parent;
      Control child = this;
      int ox = 0, oy = 0;
      while (c != null) {
        ox += child.Left; oy += child.Top;
        BackdropPanel cand = c as BackdropPanel;
        if (cand != null) { bp = cand; break; }
        child = c; c = c.Parent;
      }
      if (bp != null && bp.FrameBitmap != null) {
        g.InterpolationMode = InterpolationMode.NearestNeighbor;
        g.PixelOffsetMode = PixelOffsetMode.Half;
        g.DrawImage(bp.FrameBitmap, new Rectangle(0, 0, Width, Height), new Rectangle(ox, oy, Width, Height), GraphicsUnit.Pixel);
      } else if (Parent != null) {
        GraphicsState st = g.Save();
        g.TranslateTransform(-Left, -Top);
        using (PaintEventArgs pe = new PaintEventArgs(g, Parent.ClientRectangle)) {
          InvokePaintBackground(Parent, pe);
          InvokePaint(Parent, pe);
        }
        g.Restore(st);
      } else {
        base.OnPaintBackground(e);
      }
    }
    protected override void OnPaint(PaintEventArgs e) {
      Graphics g = e.Graphics;
      OnPaintBackground(e);
      g.SmoothingMode = SmoothingMode.AntiAlias;
      g.PixelOffsetMode = PixelOffsetMode.HighQuality;
      float box = 22f;
      float y = (Height - box) / 2f;
      RectangleF r = new RectangleF(1.5f, y, box, box);
      Color accent = Color.FromArgb(52, 150, 96);
      using (GraphicsPath p = UiGfx.RoundRect(r, 6f)) {
        if (isChecked) {
          Color top = UiGfx.Mix(accent, Color.White, 0.30f);
          Color bot = UiGfx.Mix(accent, Color.Black, 0.25f);
          using (LinearGradientBrush lg = new LinearGradientBrush(r, top, bot, 90f)) g.FillPath(lg, p);
          using (Pen bp = new Pen(Color.FromArgb(200, UiGfx.Mix(top, Color.White, 0.45f)), 1.3f)) g.DrawPath(bp, p);
          using (Pen ck = new Pen(Color.White, 2.6f)) {
            ck.StartCap = LineCap.Round; ck.EndCap = LineCap.Round; ck.LineJoin = LineJoin.Round;
            g.DrawLines(ck, new PointF[] {
              new PointF(r.X + box * 0.24f, r.Y + box * 0.52f),
              new PointF(r.X + box * 0.44f, r.Y + box * 0.72f),
              new PointF(r.X + box * 0.78f, r.Y + box * 0.28f)
            });
          }
        } else {
          using (SolidBrush b = new SolidBrush(Color.FromArgb(70, 10, 30, 52))) g.FillPath(b, p);
          using (Pen bp = new Pen(Color.FromArgb(150, 170, 215, 250), 1.4f)) g.DrawPath(bp, p);
        }
      }
      g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
      using (StringFormat sf = new StringFormat()) {
        sf.Alignment = StringAlignment.Near;
        sf.LineAlignment = StringAlignment.Center;
        sf.Trimming = StringTrimming.EllipsisCharacter;
        sf.FormatFlags = StringFormatFlags.NoWrap;
        RectangleF tr = new RectangleF(box + 12f, 0f, Math.Max(0f, Width - box - 14f), Height);
        using (SolidBrush sh = new SolidBrush(Color.FromArgb(70, 0, 0, 0))) g.DrawString(Text, Font, sh, new RectangleF(tr.X, tr.Y + 1f, tr.Width, tr.Height), sf);
        using (SolidBrush br = new SolidBrush(ForeColor)) g.DrawString(Text, Font, br, tr, sf);
      }
    }
    protected override void OnMouseDown(MouseEventArgs e) {
      if (e.Button == MouseButtons.Left) { Focus(); Checked = !Checked; }
      base.OnMouseDown(e);
    }
    protected override void OnKeyDown(KeyEventArgs e) {
      if (e.KeyCode == Keys.Space) { Checked = !Checked; e.Handled = true; }
      base.OnKeyDown(e);
    }
  }

  public class BubbleField {
    public int Width;
    public int Height;
    private Bitmap bgFrame;
    private Bitmap frame;
    private Random rnd;
    private class Bubble { public float x, y, r, vy, phase, sway, swayFreq; public Bitmap img; }
    private List<Bubble> bubbles = new List<Bubble>();
    private bool bubblesOn = true;

    public void SetBubblesOn(bool on) { bubblesOn = on; Render(); }

    public BubbleField(int w, int h) {
      Width = w; Height = h;
      frame = new Bitmap(w, h, PixelFormat.Format32bppPArgb);
      rnd = new Random(Environment.TickCount);
      bgFrame = BuildBackground(w, h);
      for (int i = 0; i < 16; i++) bubbles.Add(NewBubble(true));
      Update(0f);
    }

    // Р¤РѕРЅ РІ 1/5 СЂР°Р·РјРµСЂР°, СЂР°СЃС‚СЏРЅСѓС‚С‹Р№ Р±РёРєСѓР±РёРєРѕРј = РјСЏРіРєРѕРµ СЂР°Р·РјС‹С‚РёРµ.
    private static Bitmap BuildBackground(int w, int h) {
      int lw = Math.Max(1, w / 5);
      int lh = Math.Max(1, h / 5);
      Bitmap bg = new Bitmap(w, h, PixelFormat.Format32bppPArgb);
      using (Bitmap low = new Bitmap(lw, lh, PixelFormat.Format32bppPArgb)) {
        using (Graphics g = Graphics.FromImage(low)) {
          g.SmoothingMode = SmoothingMode.AntiAlias;
          Rectangle r = new Rectangle(0, 0, lw, lh);
          using (LinearGradientBrush lg = new LinearGradientBrush(r, Color.FromArgb(30, 100, 156), Color.FromArgb(7, 28, 50), 90f)) g.FillRectangle(lg, r);
          using (SolidBrush b = new SolidBrush(Color.FromArgb(80, 190, 230, 255))) g.FillEllipse(b, -lw * 0.25f, -lh * 0.50f, lw * 0.95f, lh * 0.80f);
          using (SolidBrush b = new SolidBrush(Color.FromArgb(50, 130, 205, 255))) g.FillEllipse(b, lw * 0.50f, lh * 0.52f, lw * 0.85f, lh * 0.85f);
          using (SolidBrush b = new SolidBrush(Color.FromArgb(34, 255, 255, 255))) g.FillEllipse(b, lw * 0.08f, lh * 0.04f, lw * 0.55f, lh * 0.16f);
        }
        using (Graphics fg = Graphics.FromImage(bg)) {
          fg.InterpolationMode = InterpolationMode.HighQualityBicubic;
          fg.PixelOffsetMode = PixelOffsetMode.HighQuality;
          fg.CompositingQuality = CompositingQuality.HighQuality;
          fg.DrawImage(low, new Rectangle(0, 0, w, h), 0, 0, lw, lh, GraphicsUnit.Pixel);
        }
      }
      return bg;
    }

    // РћРґРёРЅ СЂР°Р· РЅР° РїСѓР·С‹СЂСЊ: РјР°Р»РµРЅСЊРєРёР№ РєСЂСѓР¶РѕРє СЂР°СЃС‚СЏРіРёРІР°РµРј Р±РёРєСѓР±РёРєРѕРј РІ СЃРїСЂР°Р№С‚ РЅСѓР¶РЅРѕРіРѕ СЂР°Р·РјРµСЂР°
    // (РјСЏРіРєРёРµ СЂР°Р·РјС‹С‚С‹Рµ РєСЂР°СЏ) Рё РІС€РёРІР°РµРј РїСЂРѕР·СЂР°С‡РЅРѕСЃС‚СЊ. Р’ РєР°РґСЂРµ СЃРїСЂР°Р№С‚ СЂРёСЃСѓРµС‚СЃСЏ 1:1 вЂ” Р±С‹СЃС‚СЂРѕ.
    private static Bitmap MakeBubbleSprite(int d, float alpha) {
      // Р РёСЃСѓРµРј РІ 2x СЂР°Р·СЂРµС€РµРЅРёРё (СЃСѓРїРµСЂСЃСЌРјРїР»РёРЅРі), РїРѕС‚РѕРј СѓРјРµРЅСЊС€Р°РµРј Р±РёРєСѓР±РёРєРѕРј РґРѕ d вЂ”
      // РєРѕРЅС‚СѓСЂ Рё Р±Р»РёРє РіР»Р°РґРєРёРµ, Р±РµР· В«С€Р°РєР°Р»СЊРЅС‹С…В» РїРёРєСЃРµР»РµР№.
      int n = Math.Max(32, d) * 2;
      Bitmap big = new Bitmap(d, d, PixelFormat.Format32bppPArgb);
      using (Bitmap hi = new Bitmap(n, n, PixelFormat.Format32bppPArgb)) {
        using (Graphics g = Graphics.FromImage(hi)) {
          g.SmoothingMode = SmoothingMode.AntiAlias;
          g.PixelOffsetMode = PixelOffsetMode.HighQuality;
          float m = n * 0.05f;
          RectangleF rf = new RectangleF(m, m, n - 2 * m, n - 2 * m);
          using (GraphicsPath p = new GraphicsPath()) {
            p.AddEllipse(rf);
            using (PathGradientBrush pg = new PathGradientBrush(p)) {
              pg.CenterPoint = new PointF(n / 2f, n / 2f);
              pg.CenterColor = Color.FromArgb(22, 255, 255, 255);
              pg.SurroundColors = new Color[] { Color.FromArgb(175, 205, 238, 255) };
              pg.FocusScales = new PointF(0.45f, 0.45f);
              g.FillPath(pg, p);
            }
            using (Pen pen = new Pen(Color.FromArgb(135, 240, 250, 255), Math.Max(1.5f, n * 0.022f))) g.DrawEllipse(pen, rf);
            // РІРЅСѓС‚СЂРµРЅРЅРёР№ С‚РѕРЅРєРёР№ Р±Р»РёРє-РѕР±РѕРґРѕРє
            RectangleF rf2 = new RectangleF(rf.X + n * 0.07f, rf.Y + n * 0.07f, rf.Width - n * 0.14f, rf.Height - n * 0.14f);
            using (Pen pen2 = new Pen(Color.FromArgb(60, 255, 255, 255), Math.Max(1f, n * 0.012f))) g.DrawEllipse(pen2, rf2);
          }
          using (SolidBrush hl = new SolidBrush(Color.FromArgb(165, 255, 255, 255))) {
            g.FillEllipse(hl, n * 0.24f, n * 0.16f, n * 0.26f, n * 0.15f);
          }
        }
        using (Graphics g = Graphics.FromImage(big)) {
          g.InterpolationMode = InterpolationMode.HighQualityBicubic;
          g.PixelOffsetMode = PixelOffsetMode.HighQuality;
          g.CompositingQuality = CompositingQuality.HighQuality;
          g.DrawImage(hi, new Rectangle(0, 0, d, d), 0, 0, n, n, GraphicsUnit.Pixel);
        }
      }
      ColorMatrix cm = new ColorMatrix(new float[][] {
        new float[] {1,0,0,0,0},
        new float[] {0,1,0,0,0},
        new float[] {0,0,1,0,0},
        new float[] {0,0,0,alpha,0},
        new float[] {0,0,0,0,1}
      });
      using (ImageAttributes ia = new ImageAttributes()) {
        ia.SetColorMatrix(cm, ColorMatrixFlag.Default, ColorAdjustType.Bitmap);
        Bitmap outBmp = new Bitmap(d, d, PixelFormat.Format32bppPArgb);
        using (Graphics g = Graphics.FromImage(outBmp)) {
          g.DrawImage(big, new Rectangle(0, 0, d, d), 0, 0, d, d, GraphicsUnit.Pixel, ia);
        }
        big.Dispose();
        return outBmp;
      }
    }
    private Bubble NewBubble(bool anywhere) {
      Bubble b = new Bubble();
      float t = (float)rnd.NextDouble();
      b.r = 8f + t * t * 34f;
      b.x = (float)rnd.NextDouble() * Width;
      b.y = anywhere ? (float)rnd.NextDouble() * Height : Height + b.r + 8f;
      b.vy = 22f + (float)rnd.NextDouble() * 40f;
      b.sway = 8f + (float)rnd.NextDouble() * 16f;
      b.phase = (float)(rnd.NextDouble() * Math.PI * 2);
      b.swayFreq = 0.5f + (float)rnd.NextDouble() * 0.7f;
      float alpha = 0.35f + (float)rnd.NextDouble() * 0.45f;
      int d = (int)Math.Ceiling(b.r * 2f) + 2;
      b.img = MakeBubbleSprite(d, alpha);
      return b;
    }

    public Bitmap Frame { get { return frame; } }

    public void Update(float dt) {
      if (dt < 0f) dt = 0f;
      if (dt > 0.1f) dt = 0.1f;
      if (dt > 0f && bubblesOn) {
        for (int i = 0; i < bubbles.Count; i++) {
          Bubble b = bubbles[i];
          b.y -= b.vy * dt;
          b.phase += b.swayFreq * dt;
          if (b.y + b.r < -10f) { bubbles[i] = NewBubble(false); continue; }
        }
      }
      Render();
    }

    private void Render() {
      using (Graphics g = Graphics.FromImage(frame)) {
        g.CompositingMode = CompositingMode.SourceCopy;
        g.InterpolationMode = InterpolationMode.NearestNeighbor;
        g.PixelOffsetMode = PixelOffsetMode.Half;
        g.DrawImage(bgFrame, new Rectangle(0, 0, Width, Height), 0, 0, Width, Height, GraphicsUnit.Pixel);
        g.CompositingMode = CompositingMode.SourceOver;
        g.InterpolationMode = InterpolationMode.Bilinear;
        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
        g.CompositingQuality = CompositingQuality.HighSpeed;
        foreach (Bubble b in bubbles) {
          if (!bubblesOn) break;
          float cx = b.x + (float)Math.Sin(b.phase) * b.sway;
          g.DrawImage(b.img, cx - b.img.Width * 0.5f, b.y - b.img.Height * 0.5f, b.img.Width, b.img.Height);
        }
      }
    }
  }

  public static class PzOps {
    public static bool IsServerRunning() {
      try {
        Process[] ps = Process.GetProcessesByName("java");
        if (ps.Length == 0) return false;
        foreach (Process p in ps) {
          try {
            using (ManagementObjectSearcher s = new ManagementObjectSearcher("SELECT CommandLine FROM Win32_Process WHERE ProcessId=" + p.Id)) {
              try { s.Options.Timeout = TimeSpan.FromSeconds(3); } catch { }
              foreach (ManagementObject mo in s.Get()) {
                object cl = mo["CommandLine"];
                if (cl != null && cl.ToString().IndexOf("zombie.network.GameServer", StringComparison.OrdinalIgnoreCase) >= 0) return true;
              }
            }
          } catch { } finally { try { p.Dispose(); } catch { } }
        }
      } catch { }
      return false;
    }
  }

  public class PzTask {
    private volatile bool finished = false;
    private volatile bool success = false;
    private volatile string statusText = "";
    private string resultPath = "";
    private string errorText = "";
    private string resultExtra = "";

    public bool Finished { get { return finished; } }
    public bool Success { get { return success; } }
    public string StatusText { get { return statusText; } }
    public string ResultPath { get { return resultPath; } }
    public string ErrorText { get { return errorText; } }
    public string ResultExtra { get { return resultExtra; } }

    private static void RunThread(System.Threading.ThreadStart body) {
      System.Threading.Thread th = new System.Threading.Thread(body);
      th.IsBackground = true;
      th.Start();
    }

    public static PzTask StartBackup(string worldDir, string zipPath) {
      PzTask t = new PzTask();
      RunThread(delegate {
        try {
          t.statusText = "Создаю бэкап мира (zip)...";
          string dir = Path.GetDirectoryName(zipPath);
          if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir)) Directory.CreateDirectory(dir);
          ZipFile.CreateFromDirectory(worldDir, zipPath, CompressionLevel.Optimal, false);
          t.resultPath = zipPath;
          t.success = true;
        } catch (Exception ex) { t.errorText = ex.Message; }
        finally { t.finished = true; }
      });
      return t;
    }

    public static PzTask StartRestore(string zipPath, string worldDir, string serverName, string safetyZip) {
      PzTask t = new PzTask();
      RunThread(delegate {
        string tmp = null;
        string old = null;
        try {
          if (!string.IsNullOrEmpty(safetyZip) && Directory.Exists(worldDir)) {
            t.statusText = "Сохраняю текущий мир в бэкап...";
            string sdir = Path.GetDirectoryName(safetyZip);
            if (!string.IsNullOrEmpty(sdir) && !Directory.Exists(sdir)) Directory.CreateDirectory(sdir);
            ZipFile.CreateFromDirectory(worldDir, safetyZip, CompressionLevel.Optimal, false);
          }
          t.statusText = "Распаковываю архив...";
          string parent = Path.GetDirectoryName(worldDir);
          if (!Directory.Exists(parent)) Directory.CreateDirectory(parent);
          string stamp = DateTime.Now.ToString("yyyyMMdd_HHmmss");
          tmp = Path.Combine(parent, ".restore_" + stamp + "_" + Guid.NewGuid().ToString("N").Substring(0, 6));
          Directory.CreateDirectory(tmp);
          ZipFile.ExtractToDirectory(zipPath, tmp);
          string src = null;
          string c1 = Path.Combine(tmp, Path.Combine("Saves", Path.Combine("Multiplayer", serverName)));
          string c2 = Path.Combine(tmp, Path.Combine("Multiplayer", serverName));
          if (Directory.Exists(c1)) src = c1;
          else if (Directory.Exists(c2)) src = c2;
          else {
            try {
              foreach (string d in Directory.GetDirectories(tmp, "*", SearchOption.AllDirectories)) {
                if (string.Equals(Path.GetFileName(d), serverName, StringComparison.OrdinalIgnoreCase)) { src = d; break; }
              }
            } catch { }
            if (src == null && Directory.Exists(Path.Combine(tmp, "map"))) src = tmp;
          }
          if (src == null) {
            t.errorText = "В архиве не найден мир сервера «" + serverName + "». Восстановление отменено.";
            return;
          }
          if (Directory.Exists(worldDir)) {
            old = worldDir + ".old_" + stamp;
            Directory.Move(worldDir, old);
          }
          try {
            Directory.Move(src, worldDir);
          } catch {
            if (old != null && !Directory.Exists(worldDir)) {
              try { Directory.Move(old, worldDir); old = null; } catch { }
            }
            throw;
          }
          if (old != null) {
            try { Directory.Delete(old, true); } catch { }
            old = null;
          }
          t.success = true;
        } catch (Exception ex) { t.errorText = ex.Message; }
        finally {
          try { if (old != null && Directory.Exists(old) && !Directory.Exists(worldDir)) Directory.Move(old, worldDir); } catch { }
          try { if (tmp != null && Directory.Exists(tmp)) Directory.Delete(tmp, true); } catch { }
          t.finished = true;
        }
      });
      return t;
    }

    public static PzTask StartCopyFile(string srcPath, string destPath) {
      PzTask t = new PzTask();
      RunThread(delegate {
        try {
          t.statusText = "Копирую бэкап...";
          string dir = Path.GetDirectoryName(destPath);
          if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir)) Directory.CreateDirectory(dir);
          File.Copy(srcPath, destPath, true);
          t.resultPath = destPath;
          t.success = true;
        } catch (Exception ex) { t.errorText = ex.Message; }
        finally { t.finished = true; }
      });
      return t;
    }
    public static PzTask StartUpdateCheck(string repo, string currentVersion) {
      PzTask t = new PzTask();
      RunThread(delegate {
        try {
          t.statusText = "Проверяю обновления...";
          try { ServicePointManager.SecurityProtocol = (SecurityProtocolType)3072; } catch { }
          HttpWebRequest req = (HttpWebRequest)WebRequest.Create("https://api.github.com/repos/" + repo + "/releases/latest");
          req.UserAgent = "PZ-Server-Launcher/" + currentVersion;
          req.Accept = "application/vnd.github+json";
          req.Timeout = 10000;
          req.ReadWriteTimeout = 10000;
          using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
          using (StreamReader sr = new StreamReader(resp.GetResponseStream())) {
            string json = sr.ReadToEnd();
            Match m = Regex.Match(json, "\"tag_name\"\\s*:\\s*\"([^\"]+)\"");
            if (!m.Success) { t.errorText = "В ответе GitHub нет номера версии."; return; }
            t.resultPath = m.Groups[1].Value;
            Match u = Regex.Match(json, "\"html_url\"\\s*:\\s*\"([^\"]+)\"");
            if (u.Success) t.resultExtra = u.Groups[1].Value;
            t.success = true;
          }
        } catch (Exception ex) { t.errorText = ex.Message; }
        finally { t.finished = true; }
      });
      return t;
    }  }
}

'@
}

# ---------- конфиг (только чтение — меню открывается без запуска сервера) ----------
$script:cfg = @{}
if (Test-Path -LiteralPath $ConfigFile) {
    foreach ($line in (Get-Content -LiteralPath $ConfigFile -Encoding UTF8)) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#') -or $t.StartsWith(';')) { continue }
        $i = $t.IndexOf('=')
        if ($i -lt 1) { continue }
        $script:cfg[$t.Substring(0, $i).Trim()] = $t.Substring($i + 1).Trim()
    }
}
function Cfg($name, $default) {
    if ($script:cfg.ContainsKey($name) -and $script:cfg[$name] -ne '') { return $script:cfg[$name] }
    return $default
}
$script:githubRepo     = Cfg 'githubRepo' 'El0Dimasso/PZ-Server-Launcher'
$script:discordInvite  = Cfg 'discordInvite' ''
# Эффекты оформления (окно «Эффекты»): 1 — включено, 0 — выключено.
$script:effectBubbles   = ((Cfg 'effectBubbles' '1') -ne '0')
$script:effectOuroboros = ((Cfg 'effectOuroboros' '1') -ne '0')
$script:effectTabSlide  = ((Cfg 'effectTabSlide' '1') -ne '0')
$script:repoUrl        = 'https://github.com/' + $script:githubRepo
$script:issuesUrl      = $script:repoUrl + '/issues/new'
$script:discussionsUrl = $script:repoUrl + '/discussions'
$script:releasesUrl    = $script:repoUrl + '/releases/latest'


$serverName    = Cfg 'serverName' 'servertest'
$port          = Cfg 'port' '16261'
$backupsCount  = [int](Cfg 'backupsCount' '10')
if ($backupsCount -lt 1) { $backupsCount = 10 }

$script:serverWorldDir  = Join-Path $env:USERPROFILE ("Zomboid\Saves\Multiplayer\{0}" -f $serverName)
$script:manualBackupDir = Join-Path $env:USERPROFILE 'Zomboid\backups\manual'
$script:autoBackupDir   = Join-Path $env:USERPROFILE 'Zomboid\backups\period'
$script:keepBackupDir   = Join-Path $env:USERPROFILE 'Zomboid\backups\keep'
$script:backupsRootDir  = Join-Path $env:USERPROFILE 'Zomboid\backups'
$script:backupItems     = @()
$script:pendingAction   = ''

# ---------- бэкапы: список / восстановление / вечные копии ----------
function Get-SecretItems { return $script:backupItems }

function Update-BackupsList {
    if (-not $script:bkList) { return }
    $items = New-Object System.Collections.ArrayList
    $sources = @(
        @{ Dir = $script:autoBackupDir;   Kind = 'auto';   Accent = [System.Drawing.Color]::FromArgb(74, 170, 240) },
        @{ Dir = $script:manualBackupDir; Kind = 'manual'; Accent = [System.Drawing.Color]::FromArgb(84, 205, 150) },
        @{ Dir = $script:keepBackupDir;   Kind = 'keep';   Accent = [System.Drawing.Color]::FromArgb(250, 205, 92) }
    )
    foreach ($src in $sources) {
        if (-not (Test-Path -LiteralPath $src.Dir)) { continue }
        $files = @(Get-ChildItem -LiteralPath $src.Dir -File -Filter '*.zip' -ErrorAction SilentlyContinue)
        foreach ($f in $files) {
            [void]$items.Add([pscustomobject]@{
                Path = $f.FullName; Name = $f.Name; Kind = $src.Kind; Accent = $src.Accent
                Time = $f.LastWriteTime; Size = $f.Length
            })
        }
    }
    $sorted = @($items | Sort-Object Time -Descending)
    $script:backupItems = $sorted
    $script:bkList.Clear()
    foreach ($it in $sorted) {
        $mb = [Math]::Round($it.Size / 1MB, 1)
        $kindTxt = switch ($it.Kind) { 'auto' { 'авто' } 'manual' { 'ручной' } 'keep' { 'ВЕЧНЫЙ' } }
        $meta = ('{0}  ·  {1} МБ  ·  {2}' -f $it.Time.ToString('dd.MM.yyyy HH:mm'), $mb, $kindTxt)
        $script:bkList.Add($it.Name, $meta, $it.Accent)
    }
    if ($sorted.Count -gt 0) { $script:bkList.SelectedIndex = 0 } else { Update-BackupSelectedInfo }
}

function Get-SelectedBackupItem {
    if (-not $script:bkList) { return $null }
    $i = $script:bkList.SelectedIndex
    if ($i -lt 0 -or $i -ge $script:backupItems.Count) { return $null }
    return $script:backupItems[$i]
}

function Update-BackupSelectedInfo {
    if (-not $lblBkStatus) { return }
    $it = Get-SelectedBackupItem
    if (-not $it) {
        if ($script:backupItems.Count -eq 0) {
            $lblBkStatus.Text = 'Бэкапов пока нет. Нажми «Бэкап сейчас (навсегда)» — или запусти сервер, и появятся автобэкапы.'
        } else {
            $lblBkStatus.Text = 'Выбери бэкап в списке.'
        }
        $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
        return
    }
    switch ($it.Kind) {
        'auto'   { $lblBkStatus.Text = "Автобэкап сервера (Zomboid\backups\period). Сервер хранит последние $backupsCount шт. и сам удаляет старые." }
        'manual' { $lblBkStatus.Text = 'Ручной бэкап (Zomboid\backups\manual). Сам не удаляется, но его можно стереть кнопкой «Удалить выбранный».' }
        'keep'   { $lblBkStatus.Text = 'ВЕЧНЫЙ бэкап (Zomboid\backups\keep). Хранится, пока сам не удалишь.' }
    }
    $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
}

function Test-PzServerRunning {
    try {
        if ('PzUI.PzOps' -as [type]) { return [PzUI.PzOps]::IsServerRunning() }
    } catch { }
    try {
        if (@([System.Diagnostics.Process]::GetProcessesByName('java')).Count -eq 0) { return $false }
        $procs = @(Get-CimInstance Win32_Process -Filter "Name='java.exe'" -ErrorAction SilentlyContinue)
        foreach ($p in $procs) {
            if ($p.CommandLine -and $p.CommandLine -match 'zombie\.network\.GameServer') { return $true }
        }
    } catch { }
    return $false
}

function Assert-ServerStopped([string]$action) {
    if (Test-PzServerRunning) {
        [System.Windows.Forms.MessageBox]::Show($form, ("Сервер ещё работает. Сначала нажми «Сохранить и остановить» в окне сервера, потом уже {0}." -f $action), 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        return $false
    }
    return $true
}

function Get-WorldDirSizeMb {
    if (-not (Test-Path -LiteralPath $script:serverWorldDir)) { return -1 }
    $sum = (Get-ChildItem -LiteralPath $script:serverWorldDir -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    if ($null -eq $sum) { $sum = 0 }
    return [Math]::Round($sum / 1MB, 1)
}

function Read-Prompt([string]$title, [string]$prompt, [string]$default = '') {
    try {
        Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction SilentlyContinue
        $r = [Microsoft.VisualBasic.Interaction]::InputBox($prompt, $title, $default)
        if ([string]::IsNullOrWhiteSpace($r)) { return $null }
        return $r.Trim()
    } catch { return $null }
}

function Backup-ServerWorld {
    if (-not (Test-Path -LiteralPath $script:serverWorldDir)) {
        [System.Windows.Forms.MessageBox]::Show($form, "Мира сервера нет — бэкапить нечего:`r`n$($script:serverWorldDir)", 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        return $null
    }
    try {
        if (-not (Test-Path -LiteralPath $script:manualBackupDir)) { New-Item -ItemType Directory -Force -Path $script:manualBackupDir | Out-Null }
        $stamp = (Get-Date).ToString('yyyy-MM-dd_HH-mm-ss')
        $zip = Join-Path $script:manualBackupDir ("{0}_world_{1}.zip" -f $serverName, $stamp)
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::CreateFromDirectory($script:serverWorldDir, $zip, [System.IO.Compression.CompressionLevel]::Optimal, $false)
        return $zip
    } catch {
        [System.Windows.Forms.MessageBox]::Show($form, ('Не удалось сделать бэкап мира: ' + $_.Exception.Message), 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return $null
    }
}

function Backup-ServerWorldKeep([string]$label) {
    if (-not (Test-Path -LiteralPath $script:serverWorldDir)) {
        [System.Windows.Forms.MessageBox]::Show($form, "Мира сервера нет — бэкапить нечего:`r`n$($script:serverWorldDir)", 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        return $null
    }
    try {
        if (-not (Test-Path -LiteralPath $script:keepBackupDir)) { New-Item -ItemType Directory -Force -Path $script:keepBackupDir | Out-Null }
        $stamp = (Get-Date).ToString('yyyy-MM-dd_HH-mm-ss')
        $base = ''
        if ($label) { $base = ($label -replace '[^\p{L}\p{Nd}_\-]+', '_').Trim('_') }
        if (-not $base) { $base = "{0}_keep_{1}" -f $serverName, $stamp }
        if ($base -notmatch '\.zip$') { $base = $base + '.zip' }
        $zip = Join-Path $script:keepBackupDir $base
        $n = 1
        while (Test-Path -LiteralPath $zip) {
            $zip = Join-Path $script:keepBackupDir (([IO.Path]::GetFileNameWithoutExtension($base)) + "_$n.zip")
            $n++
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::CreateFromDirectory($script:serverWorldDir, $zip, [System.IO.Compression.CompressionLevel]::Optimal, $false)
        return $zip
    } catch {
        [System.Windows.Forms.MessageBox]::Show($form, ('Не удалось сделать вечный бэкап: ' + $_.Exception.Message), 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return $null
    }
}

function Restore-ServerWorldFromZip([string]$zipPath) {
    $tmp = $null
    $old = $null
    $staged = $null
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $stamp = (Get-Date).ToString('yyyyMMdd_HHmmss')
        $tmp = Join-Path $env:TEMP ("pz_restore_{0}_{1}" -f $stamp, ([guid]::NewGuid().ToString('N').Substring(0, 6)))
        New-Item -ItemType Directory -Force -Path $tmp | Out-Null
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $tmp)
        $src = $null
        $c1 = Join-Path $tmp ("Saves\Multiplayer\{0}" -f $serverName)
        $c2 = Join-Path $tmp ("Multiplayer\{0}" -f $serverName)
        if (Test-Path -LiteralPath $c1) { $src = $c1 }
        elseif (Test-Path -LiteralPath $c2) { $src = $c2 }
        else {
            $found = Get-ChildItem -LiteralPath $tmp -Directory -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $serverName } | Select-Object -First 1
            if ($found) { $src = $found.FullName }
            elseif (Test-Path -LiteralPath (Join-Path $tmp 'map')) { $src = $tmp }
        }
        if (-not $src) {
            [System.Windows.Forms.MessageBox]::Show($form, ("В архиве не найден мир сервера «{0}». Восстановление отменено." -f $serverName), 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return $false
        }
        $parent = Split-Path -Parent $script:serverWorldDir
        if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
        $staged = Join-Path $parent (".restore_{0}_{1}" -f $stamp, ([guid]::NewGuid().ToString('N').Substring(0, 6)))
        Copy-Item -LiteralPath $src -Destination $staged -Recurse -Force
        if (Test-Path -LiteralPath $script:serverWorldDir) {
            $old = $script:serverWorldDir + ".old_$stamp"
            Move-Item -LiteralPath $script:serverWorldDir -Destination $old -Force
        }
        try {
            Move-Item -LiteralPath $staged -Destination $script:serverWorldDir -Force
        } catch {
            if ($old -and -not (Test-Path -LiteralPath $script:serverWorldDir)) {
                try { Move-Item -LiteralPath $old -Destination $script:serverWorldDir -Force } catch { }
            }
            throw
        }
        $staged = $null
        if ($old) { Remove-Item -LiteralPath $old -Recurse -Force -ErrorAction SilentlyContinue }
        return $true
    } catch {
        [System.Windows.Forms.MessageBox]::Show($form, ('Не удалось восстановить мир из бэкапа: ' + $_.Exception.Message + "`r`nПроверь, что сервер остановлен и архив не повреждён."), 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return $false
    } finally {
        if ($tmp -and (Test-Path -LiteralPath $tmp)) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
        if ($staged -and (Test-Path -LiteralPath $staged)) { Remove-Item -LiteralPath $staged -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Get-BackupCountsText {
    $auto = 0; $manual = 0; $keep = 0
    if (Test-Path -LiteralPath $script:autoBackupDir) { $auto = @(Get-ChildItem -LiteralPath $script:autoBackupDir -File -Filter '*.zip' -ErrorAction SilentlyContinue).Count }
    if (Test-Path -LiteralPath $script:manualBackupDir) { $manual = @(Get-ChildItem -LiteralPath $script:manualBackupDir -File -Filter '*.zip' -ErrorAction SilentlyContinue).Count }
    if (Test-Path -LiteralPath $script:keepBackupDir) { $keep = @(Get-ChildItem -LiteralPath $script:keepBackupDir -File -Filter '*.zip' -ErrorAction SilentlyContinue).Count }
    return "авто: $auto, ручные: $manual, вечные: $keep"
}

# ---------- фон ----------
function New-MenuBackdrop([int]$w, [int]$h) {
    $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $rect = New-Object System.Drawing.Rectangle(0, 0, $w, $h)
    $lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rect, [System.Drawing.Color]::FromArgb(28, 98, 152), [System.Drawing.Color]::FromArgb(8, 30, 54), 90.0)
    $g.FillRectangle($lg, $rect)
    $b1 = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(34, 210, 240, 255))
    $g.FillEllipse($b1, [int]($w * 0.12), [int]($h * 0.06), [int]($w * 1.05), [int]($h * 0.42))
    $b1.Dispose()
    $rnd = New-Object System.Random(7)
    for ($i = 0; $i -lt 18; $i++) {
        $d = $rnd.Next(24, 120)
        $x = $rnd.Next(-10, [Math]::Max(1, ($w - 10)))
        $y = $rnd.Next(-10, [Math]::Max(1, ($h - 10)))
        $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(40, 220, 242, 255), 1.2)
        $g.DrawEllipse($pen, $x, $y, $d, $d)
        $pen.Dispose()
        $hl = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(55, 255, 255, 255))
        $g.FillEllipse($hl, [int]($x + $d * 0.22), [int]($y + $d * 0.16), [int]($d * 0.22), [int]($d * 0.16))
        $hl.Dispose()
    }
    $lg.Dispose(); $g.Dispose()
    return $bmp
}

function Set-Btn($b, [System.Drawing.Color]$color, [int]$fontSize = 10) {
    $b.BaseColor = $color
    $b.Font = New-Object System.Drawing.Font('Segoe UI', $fontSize, [System.Drawing.FontStyle]::Bold)
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
}

$form = New-Object System.Windows.Forms.Form
$form.Text = "Project Zomboid — меню сервера (v$launcherVersion)"
$form.ClientSize = New-Object System.Drawing.Size(700, 480)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.MinimizeBox = $true
$form.BackColor = [System.Drawing.Color]::FromArgb(10, 32, 56)
$form.ForeColor = [System.Drawing.Color]::White

# ---------- анимированный фон: пузыри всплывают, картинка рендерится в 1/4 размера и растягивается = блюр ----------
$script:bubbleField = [PzUI.BubbleField]::new(700, 480)
$script:backdropFrame = $script:bubbleField.Frame

$backdrop = New-Object PzUI.BackdropPanel
$backdrop.Location = New-Object System.Drawing.Point(0, 0)
$backdrop.Size = New-Object System.Drawing.Size(700, 480)
$backdrop.FrameBitmap = $script:backdropFrame
$form.Controls.Add($backdrop)

# ---------- главная страница меню ----------
$pageMain = New-Object PzUI.BackdropPanel
$pageMain.Location = New-Object System.Drawing.Point(0, 0)
$pageMain.Size = New-Object System.Drawing.Size(700, 480)
$pageMain.FrameBitmap = $script:backdropFrame
$pageMain.Visible = $true
$backdrop.Controls.Add($pageMain)

$lblTitle = New-Object PzUI.FloatLabel
$lblTitle.Location = New-Object System.Drawing.Point(30, 22)
$lblTitle.Size = New-Object System.Drawing.Size(640, 36)
$lblTitle.Font = New-Object System.Drawing.Font('Segoe UI', 16, [System.Drawing.FontStyle]::Bold)
$lblTitle.ForeColor = [System.Drawing.Color]::White
$lblTitle.BackColor = [System.Drawing.Color]::Transparent
$lblTitle.Text = 'Project Zomboid — сервер'
$pageMain.Controls.Add($lblTitle)

$lblSub = New-Object PzUI.FloatLabel
$lblSub.Location = New-Object System.Drawing.Point(30, 58)
$lblSub.Size = New-Object System.Drawing.Size(640, 20)
$lblSub.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblSub.ForeColor = [System.Drawing.Color]::FromArgb(200, 228, 248)
$lblSub.BackColor = [System.Drawing.Color]::Transparent
$lblSub.Text = 'Меню запуска: выбери, что сделать. Сервер ещё не запущен.'
$pageMain.Controls.Add($lblSub)

$lblInfo = New-Object PzUI.FloatLabel
$lblInfo.Location = New-Object System.Drawing.Point(30, 90)
$lblInfo.Size = New-Object System.Drawing.Size(640, 76)
$lblInfo.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
$lblInfo.ForeColor = [System.Drawing.Color]::FromArgb(224, 240, 252)
$lblInfo.BackColor = [System.Drawing.Color]::Transparent
$lblInfo.Text = ''
$pageMain.Controls.Add($lblInfo)

$btnStart = New-Object PzUI.AeroButton
$btnStart.Location = New-Object System.Drawing.Point(30, 182)
$btnStart.Size = New-Object System.Drawing.Size(640, 52)
$btnStart.Text = 'Запустить сервер'
Set-Btn $btnStart ([System.Drawing.Color]::FromArgb(38, 140, 78)) 11
$btnStart.TabStop = $false
$pageMain.Controls.Add($btnStart)

$btnBackups = New-Object PzUI.AeroButton
$btnBackups.Location = New-Object System.Drawing.Point(30, 246)
$btnBackups.Size = New-Object System.Drawing.Size(315, 46)
$btnBackups.Text = 'Бэкапы и восстановление'
Set-Btn $btnBackups ([System.Drawing.Color]::FromArgb(44, 126, 186)) 9.5
$btnBackups.TabStop = $false
$pageMain.Controls.Add($btnBackups)

$btnSettings = New-Object PzUI.AeroButton
$btnSettings.Location = New-Object System.Drawing.Point(355, 246)
$btnSettings.Size = New-Object System.Drawing.Size(315, 46)
$btnSettings.Text = 'Настройки сервера (server-config.ini)'
Set-Btn $btnSettings ([System.Drawing.Color]::FromArgb(44, 126, 186)) 9.5
$btnSettings.TabStop = $false
$pageMain.Controls.Add($btnSettings)

$btnFolder = New-Object PzUI.AeroButton
$btnFolder.Location = New-Object System.Drawing.Point(30, 302)
$btnFolder.Size = New-Object System.Drawing.Size(315, 46)
$btnFolder.Text = 'Открыть папку Zomboid'
Set-Btn $btnFolder ([System.Drawing.Color]::FromArgb(44, 126, 186)) 9.5
$btnFolder.TabStop = $false
$pageMain.Controls.Add($btnFolder)

$btnExit = New-Object PzUI.AeroButton
$btnExit.Location = New-Object System.Drawing.Point(355, 302)
$btnExit.Size = New-Object System.Drawing.Size(315, 46)
$btnExit.Text = 'Выход'
Set-Btn $btnExit ([System.Drawing.Color]::FromArgb(152, 58, 58)) 9.5
$btnExit.TabStop = $false
$pageMain.Controls.Add($btnExit)

$btnAbout = New-Object PzUI.AeroButton
$btnAbout.Location = New-Object System.Drawing.Point(30, 358)
$btnAbout.Size = New-Object System.Drawing.Size(154, 34)
$btnAbout.Text = 'О проекте'
Set-Btn $btnAbout ([System.Drawing.Color]::FromArgb(44, 126, 186)) 8.5
$btnAbout.TabStop = $false
$pageMain.Controls.Add($btnAbout)

$btnReport = New-Object PzUI.AeroButton
$btnReport.Location = New-Object System.Drawing.Point(192, 358)
$btnReport.Size = New-Object System.Drawing.Size(154, 34)
$btnReport.Text = 'Сообщить о баге'
Set-Btn $btnReport ([System.Drawing.Color]::FromArgb(44, 126, 186)) 8.5
$btnReport.TabStop = $false
$pageMain.Controls.Add($btnReport)

$btnUpdates = New-Object PzUI.AeroButton
$btnUpdates.Location = New-Object System.Drawing.Point(354, 358)
$btnUpdates.Size = New-Object System.Drawing.Size(154, 34)
$btnUpdates.Text = 'Обновления'
Set-Btn $btnUpdates ([System.Drawing.Color]::FromArgb(38, 140, 78)) 8.5
$btnUpdates.TabStop = $false
$pageMain.Controls.Add($btnUpdates)

$btnEffects = New-Object PzUI.AeroButton
$btnEffects.Location = New-Object System.Drawing.Point(516, 358)
$btnEffects.Size = New-Object System.Drawing.Size(154, 34)
$btnEffects.Text = 'Эффекты'
Set-Btn $btnEffects ([System.Drawing.Color]::FromArgb(44, 126, 186)) 8.5
$btnEffects.TabStop = $false
$pageMain.Controls.Add($btnEffects)

$lblFooter = New-Object PzUI.FloatLabel
$lblFooter.Location = New-Object System.Drawing.Point(30, 398)
$lblFooter.Size = New-Object System.Drawing.Size(640, 36)
$lblFooter.Font = New-Object System.Drawing.Font('Segoe UI', 8)
$lblFooter.ForeColor = [System.Drawing.Color]::FromArgb(190, 220, 242)
$lblFooter.BackColor = [System.Drawing.Color]::Transparent
$lblFooter.Text = "Меню открывается сразу и не требует запуска сервера.`r`nСохранение и остановка сервера — кнопкой в окне сервера (вкладка «Сервер»).  ·  v$launcherVersion"
$pageMain.Controls.Add($lblFooter)

$lblUpdateMain = New-Object PzUI.FloatLabel
$lblUpdateMain.Location = New-Object System.Drawing.Point(30, 436)
$lblUpdateMain.Size = New-Object System.Drawing.Size(640, 26)
$lblUpdateMain.Font = New-Object System.Drawing.Font('Segoe UI', 8.5, [System.Drawing.FontStyle]::Bold)
$lblUpdateMain.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 140)
$lblUpdateMain.BackColor = [System.Drawing.Color]::Transparent
$lblUpdateMain.Text = ''
$pageMain.Controls.Add($lblUpdateMain)

# ---------- страница «Бэкапы» ----------
$pageBackups = New-Object PzUI.BackdropPanel
$pageBackups.Location = New-Object System.Drawing.Point(0, 0)
$pageBackups.Size = New-Object System.Drawing.Size(700, 480)
$pageBackups.FrameBitmap = $script:backdropFrame
$pageBackups.Visible = $false
$backdrop.Controls.Add($pageBackups)

$lblBkTitle = New-Object PzUI.FloatLabel
$lblBkTitle.Location = New-Object System.Drawing.Point(24, 18)
$lblBkTitle.Size = New-Object System.Drawing.Size(520, 28)
$lblBkTitle.Font = New-Object System.Drawing.Font('Segoe UI', 13, [System.Drawing.FontStyle]::Bold)
$lblBkTitle.ForeColor = [System.Drawing.Color]::White
$lblBkTitle.BackColor = [System.Drawing.Color]::Transparent
$lblBkTitle.Text = 'Бэкапы мира'
$pageBackups.Controls.Add($lblBkTitle)

$lblBkSub = New-Object PzUI.FloatLabel
$lblBkSub.Location = New-Object System.Drawing.Point(24, 52)
$lblBkSub.Size = New-Object System.Drawing.Size(652, 20)
$lblBkSub.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
$lblBkSub.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
$lblBkSub.BackColor = [System.Drawing.Color]::Transparent
$lblBkSub.Text = 'Авто — сервер ротирует сам; ручные и вечные — твои, система их не удаляет.'
$pageBackups.Controls.Add($lblBkSub)

$btnBkBack = New-Object PzUI.AeroButton
$btnBkBack.Location = New-Object System.Drawing.Point(592, 18)
$btnBkBack.Size = New-Object System.Drawing.Size(84, 32)
$btnBkBack.Text = 'Назад'
Set-Btn $btnBkBack ([System.Drawing.Color]::FromArgb(44, 126, 186)) 9
$btnBkBack.TabStop = $false
$pageBackups.Controls.Add($btnBkBack)

$bkList = New-Object PzUI.AeroList
$bkList.Location = New-Object System.Drawing.Point(24, 78)
$bkList.Size = New-Object System.Drawing.Size(652, 230)
$bkList.EmptyText = 'Бэкапов пока нет. Нажми «Бэкап сейчас (навсегда)» — или запусти сервер, и появятся автобэкапы.'
$pageBackups.Controls.Add($bkList)
$script:bkList = $bkList

$btnBkRestore = New-Object PzUI.AeroButton
$btnBkRestore.Location = New-Object System.Drawing.Point(24, 318)
$btnBkRestore.Size = New-Object System.Drawing.Size(200, 38)
$btnBkRestore.Text = 'Восстановить из бэкапа'
Set-Btn $btnBkRestore ([System.Drawing.Color]::FromArgb(44, 126, 186)) 9
$btnBkRestore.TabStop = $false
$pageBackups.Controls.Add($btnBkRestore)

$btnBkKeep = New-Object PzUI.AeroButton
$btnBkKeep.Location = New-Object System.Drawing.Point(236, 318)
$btnBkKeep.Size = New-Object System.Drawing.Size(200, 38)
$btnBkKeep.Text = 'Закрепить навсегда'
Set-Btn $btnBkKeep ([System.Drawing.Color]::FromArgb(38, 140, 78)) 9
$btnBkKeep.TabStop = $false
$pageBackups.Controls.Add($btnBkKeep)

$btnBkNow = New-Object PzUI.AeroButton
$btnBkNow.Location = New-Object System.Drawing.Point(448, 318)
$btnBkNow.Size = New-Object System.Drawing.Size(228, 38)
$btnBkNow.Text = 'Бэкап сейчас (навсегда)'
Set-Btn $btnBkNow ([System.Drawing.Color]::FromArgb(38, 140, 78)) 9
$btnBkNow.TabStop = $false
$pageBackups.Controls.Add($btnBkNow)

$btnBkRefresh = New-Object PzUI.AeroButton
$btnBkRefresh.Location = New-Object System.Drawing.Point(24, 362)
$btnBkRefresh.Size = New-Object System.Drawing.Size(200, 36)
$btnBkRefresh.Text = 'Обновить список'
Set-Btn $btnBkRefresh ([System.Drawing.Color]::FromArgb(44, 126, 186)) 9
$btnBkRefresh.TabStop = $false
$pageBackups.Controls.Add($btnBkRefresh)

$btnBkFolder = New-Object PzUI.AeroButton
$btnBkFolder.Location = New-Object System.Drawing.Point(236, 362)
$btnBkFolder.Size = New-Object System.Drawing.Size(200, 36)
$btnBkFolder.Text = 'Открыть папку бэкапов'
Set-Btn $btnBkFolder ([System.Drawing.Color]::FromArgb(44, 126, 186)) 9
$btnBkFolder.TabStop = $false
$pageBackups.Controls.Add($btnBkFolder)

$btnBkDelete = New-Object PzUI.AeroButton
$btnBkDelete.Location = New-Object System.Drawing.Point(448, 362)
$btnBkDelete.Size = New-Object System.Drawing.Size(228, 36)
$btnBkDelete.Text = 'Удалить выбранный'
Set-Btn $btnBkDelete ([System.Drawing.Color]::FromArgb(152, 58, 58)) 9
$btnBkDelete.TabStop = $false
$pageBackups.Controls.Add($btnBkDelete)

$lblBkStatus = New-Object PzUI.FloatLabel
$lblBkStatus.Location = New-Object System.Drawing.Point(24, 410)
$lblBkStatus.Size = New-Object System.Drawing.Size(652, 44)
$lblBkStatus.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
$lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
$lblBkStatus.BackColor = [System.Drawing.Color]::Transparent
$lblBkStatus.Text = ''
$pageBackups.Controls.Add($lblBkStatus)

$script:bkList.Add_SelectionChanged({ Update-BackupSelectedInfo })

# ---------- страница «О проекте» ----------
$pageAbout = New-Object PzUI.BackdropPanel
$pageAbout.Location = New-Object System.Drawing.Point(0, 0)
$pageAbout.Size = New-Object System.Drawing.Size(700, 480)
$pageAbout.FrameBitmap = $script:backdropFrame
$pageAbout.Visible = $false
$backdrop.Controls.Add($pageAbout)

$lblAboutTitle = New-Object PzUI.FloatLabel
$lblAboutTitle.Location = New-Object System.Drawing.Point(24, 18)
$lblAboutTitle.Size = New-Object System.Drawing.Size(520, 28)
$lblAboutTitle.Font = New-Object System.Drawing.Font('Segoe UI', 13, [System.Drawing.FontStyle]::Bold)
$lblAboutTitle.ForeColor = [System.Drawing.Color]::White
$lblAboutTitle.BackColor = [System.Drawing.Color]::Transparent
$lblAboutTitle.Text = 'О проекте'
$pageAbout.Controls.Add($lblAboutTitle)

$btnAboutBack = New-Object PzUI.AeroButton
$btnAboutBack.Location = New-Object System.Drawing.Point(592, 18)
$btnAboutBack.Size = New-Object System.Drawing.Size(84, 32)
$btnAboutBack.Text = 'Назад'
Set-Btn $btnAboutBack ([System.Drawing.Color]::FromArgb(44, 126, 186)) 9
$btnAboutBack.TabStop = $false
$pageAbout.Controls.Add($btnAboutBack)

$lblAboutInfo = New-Object PzUI.FloatLabel
$lblAboutInfo.Location = New-Object System.Drawing.Point(24, 56)
$lblAboutInfo.Size = New-Object System.Drawing.Size(652, 72)
$lblAboutInfo.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblAboutInfo.ForeColor = [System.Drawing.Color]::FromArgb(224, 240, 252)
$lblAboutInfo.BackColor = [System.Drawing.Color]::Transparent
$lblAboutInfo.Text = "PZ Server Launcher v$launcherVersion — лаунчер выделенного сервера Project Zomboid (Build 42.23.0).`r`nМеню запуска, моды, админ-панель, редактор мира и бэкапы в одном окне.`r`nИсходники и релизы: $($script:repoUrl)"
$pageAbout.Controls.Add($lblAboutInfo)

$btnAboutGithub = New-Object PzUI.AeroButton
$btnAboutGithub.Location = New-Object System.Drawing.Point(24, 148)
$btnAboutGithub.Size = New-Object System.Drawing.Size(318, 42)
$btnAboutGithub.Text = 'GitHub репозиторий'
Set-Btn $btnAboutGithub ([System.Drawing.Color]::FromArgb(44, 126, 186)) 9
$btnAboutGithub.TabStop = $false
$pageAbout.Controls.Add($btnAboutGithub)

$btnAboutIssues = New-Object PzUI.AeroButton
$btnAboutIssues.Location = New-Object System.Drawing.Point(358, 148)
$btnAboutIssues.Size = New-Object System.Drawing.Size(318, 42)
$btnAboutIssues.Text = 'Сообщить о баге'
Set-Btn $btnAboutIssues ([System.Drawing.Color]::FromArgb(44, 126, 186)) 9
$btnAboutIssues.TabStop = $false
$pageAbout.Controls.Add($btnAboutIssues)

$btnAboutDiscuss = New-Object PzUI.AeroButton
$btnAboutDiscuss.Location = New-Object System.Drawing.Point(24, 200)
$btnAboutDiscuss.Size = New-Object System.Drawing.Size(318, 42)
$btnAboutDiscuss.Text = 'Обсуждения (Discussions)'
Set-Btn $btnAboutDiscuss ([System.Drawing.Color]::FromArgb(44, 126, 186)) 9
$btnAboutDiscuss.TabStop = $false
$pageAbout.Controls.Add($btnAboutDiscuss)

$btnAboutDiscord = New-Object PzUI.AeroButton
$btnAboutDiscord.Location = New-Object System.Drawing.Point(358, 200)
$btnAboutDiscord.Size = New-Object System.Drawing.Size(318, 42)
$btnAboutDiscord.Text = 'Discord-сообщество'
Set-Btn $btnAboutDiscord ([System.Drawing.Color]::FromArgb(88, 101, 242)) 9
$btnAboutDiscord.TabStop = $false
$pageAbout.Controls.Add($btnAboutDiscord)

$btnAboutLatest = New-Object PzUI.AeroButton
$btnAboutLatest.Location = New-Object System.Drawing.Point(24, 252)
$btnAboutLatest.Size = New-Object System.Drawing.Size(318, 42)
$btnAboutLatest.Text = 'Скачать последнюю версию'
Set-Btn $btnAboutLatest ([System.Drawing.Color]::FromArgb(44, 126, 186)) 9
$btnAboutLatest.TabStop = $false
$pageAbout.Controls.Add($btnAboutLatest)

$btnAboutCheck = New-Object PzUI.AeroButton
$btnAboutCheck.Location = New-Object System.Drawing.Point(358, 252)
$btnAboutCheck.Size = New-Object System.Drawing.Size(318, 42)
$btnAboutCheck.Text = 'Проверить обновления'
Set-Btn $btnAboutCheck ([System.Drawing.Color]::FromArgb(38, 140, 78)) 9
$btnAboutCheck.TabStop = $false
$pageAbout.Controls.Add($btnAboutCheck)

$lblAboutStatus = New-Object PzUI.FloatLabel
$lblAboutStatus.Location = New-Object System.Drawing.Point(24, 310)
$lblAboutStatus.Size = New-Object System.Drawing.Size(652, 150)
$lblAboutStatus.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
$lblAboutStatus.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
$lblAboutStatus.BackColor = [System.Drawing.Color]::Transparent
$lblAboutStatus.Text = "Кнопка «Проверить обновления» спрашивает GitHub Releases и сравнивает с версией v$launcherVersion.`r`nБаги и пожелания — в Issues, общение — в Discussions.`r`nСсылку на Discord можно задать в server-config.ini: discordInvite=https://discord.gg/..."
$pageAbout.Controls.Add($lblAboutStatus)

# ---------- страница «Эффекты» ----------
$pageEffects = New-Object PzUI.BackdropPanel
$pageEffects.Location = New-Object System.Drawing.Point(0, 0)
$pageEffects.Size = New-Object System.Drawing.Size(700, 480)
$pageEffects.FrameBitmap = $script:backdropFrame
$pageEffects.Visible = $false
$backdrop.Controls.Add($pageEffects)

$lblFxTitle = New-Object PzUI.FloatLabel
$lblFxTitle.Location = New-Object System.Drawing.Point(24, 18)
$lblFxTitle.Size = New-Object System.Drawing.Size(520, 28)
$lblFxTitle.Font = New-Object System.Drawing.Font('Segoe UI', 13, [System.Drawing.FontStyle]::Bold)
$lblFxTitle.ForeColor = [System.Drawing.Color]::White
$lblFxTitle.BackColor = [System.Drawing.Color]::Transparent
$lblFxTitle.Text = 'Эффекты оформления'
$pageEffects.Controls.Add($lblFxTitle)

$btnFxBack = New-Object PzUI.AeroButton
$btnFxBack.Location = New-Object System.Drawing.Point(592, 18)
$btnFxBack.Size = New-Object System.Drawing.Size(84, 32)
$btnFxBack.Text = 'Назад'
Set-Btn $btnFxBack ([System.Drawing.Color]::FromArgb(44, 126, 186)) 9
$btnFxBack.TabStop = $false
$pageEffects.Controls.Add($btnFxBack)

$lblFxSub = New-Object PzUI.FloatLabel
$lblFxSub.Location = New-Object System.Drawing.Point(24, 54)
$lblFxSub.Size = New-Object System.Drawing.Size(652, 22)
$lblFxSub.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblFxSub.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
$lblFxSub.BackColor = [System.Drawing.Color]::Transparent
$lblFxSub.Text = 'Галка — эффект включён. Выключенные эффекты не рисуются и не тормозят окно.'
$pageEffects.Controls.Add($lblFxSub)

$chkFxBubbles = New-Object PzUI.AeroCheck
$chkFxBubbles.Location = New-Object System.Drawing.Point(24, 96)
$chkFxBubbles.Size = New-Object System.Drawing.Size(652, 44)
$chkFxBubbles.Text = 'Пузыри на фоне меню'
$chkFxBubbles.Checked = [bool]$script:effectBubbles
$pageEffects.Controls.Add($chkFxBubbles)

$chkFxOuro = New-Object PzUI.AeroCheck
$chkFxOuro.Location = New-Object System.Drawing.Point(24, 150)
$chkFxOuro.Size = New-Object System.Drawing.Size(652, 44)
$chkFxOuro.Text = 'Уроборос на экране загрузки сервера'
$chkFxOuro.Checked = [bool]$script:effectOuroboros
$pageEffects.Controls.Add($chkFxOuro)

$chkFxSlide = New-Object PzUI.AeroCheck
$chkFxSlide.Location = New-Object System.Drawing.Point(24, 204)
$chkFxSlide.Size = New-Object System.Drawing.Size(652, 44)
$chkFxSlide.Text = 'Плавная анимация вкладок в окне сервера'
$chkFxSlide.Checked = [bool]$script:effectTabSlide
$pageEffects.Controls.Add($chkFxSlide)

$lblFxStatus = New-Object PzUI.FloatLabel
$lblFxStatus.Location = New-Object System.Drawing.Point(24, 266)
$lblFxStatus.Size = New-Object System.Drawing.Size(652, 60)
$lblFxStatus.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
$lblFxStatus.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
$lblFxStatus.BackColor = [System.Drawing.Color]::Transparent
$lblFxStatus.Text = 'Настройки сохраняются в server-config.ini (effectBubbles, effectOuroboros, effectTabSlide).'
$pageEffects.Controls.Add($lblFxStatus)

function Set-LauncherCfgValue([string]$key, [string]$value) {
    try {
        if (-not (Test-Path -LiteralPath $ConfigFile)) { return }
        $lines = New-Object System.Collections.Generic.List[string]
        foreach ($l in @(Get-Content -LiteralPath $ConfigFile -Encoding UTF8)) { $lines.Add($l) }
        $found = $false
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match ('^\s*' + [regex]::Escape($key) + '\s*=')) {
                $lines[$i] = "$key=$value"; $found = $true; break
            }
        }
        if (-not $found) { $lines.Add("$key=$value") }
        [System.IO.File]::WriteAllLines($ConfigFile, $lines.ToArray(), (New-Object System.Text.UTF8Encoding($true)))
        $script:cfg[$key] = $value
    } catch { }
}

# ---------- обновление информации и навигация ----------
function Update-MainInfo {
    $worldTxt = 'мира ещё нет (создастся при первом запуске)'
    if (Test-Path -LiteralPath $script:serverWorldDir) {
        $worldTxt = "мир на месте ($(Get-WorldDirSizeMb) МБ)"
    }
    $bkTxt = Get-BackupCountsText
    $lblInfo.Text = "Сервер: $serverName   ·   порт UDP $port`r`nМир: $worldTxt`r`nБэкапы: $bkTxt"
    $lblSub.Text = 'Меню запуска: выбери, что сделать. Сервер ещё не запущен.'
}

function Show-Page([string]$name) {
    $pageMain.Visible = $false
    $pageBackups.Visible = $false
    $pageAbout.Visible = $false
    $pageEffects.Visible = $false
    if ($name -eq 'backups') {
        $pageBackups.Visible = $true
        $pageBackups.BringToFront()
        Update-BackupsList
        Update-BackupSelectedInfo
    } elseif ($name -eq 'about') {
        $pageAbout.Visible = $true
        $pageAbout.BringToFront()
    } elseif ($name -eq 'effects') {
        $pageEffects.Visible = $true
        $pageEffects.BringToFront()
    } else {
        $pageMain.Visible = $true
        $pageMain.BringToFront()
        Update-MainInfo
    }
}

$btnStart.Add_Click({
    $script:pendingAction = 'start'
    $form.Close()
})
$btnBackups.Add_Click({ Show-Page 'backups' })
$btnSettings.Add_Click({
    try {
        if (Test-Path -LiteralPath $ConfigFile) {
            Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $ConfigFile + '"') | Out-Null
        } else {
            [System.Windows.Forms.MessageBox]::Show($form, "Файл настроек не найден:`r`n$ConfigFile", 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        }
    } catch { }
})
$btnFolder.Add_Click({
    try {
        $z = Join-Path $env:USERPROFILE 'Zomboid'
        if (-not (Test-Path -LiteralPath $z)) { New-Item -ItemType Directory -Force -Path $z | Out-Null }
        Start-Process -FilePath 'explorer.exe' -ArgumentList $z | Out-Null
    } catch { }
})
$btnExit.Add_Click({ $form.Close() })

$btnBkBack.Add_Click({ Show-Page 'main' })
$btnBkRefresh.Add_Click({
    Update-BackupsList
    $lblBkStatus.Text = 'Список обновлён: ' + (Get-Date).ToString('HH:mm:ss') + "  (бэкапов: $($script:backupItems.Count))"
    $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
})
$btnBkFolder.Add_Click({
    try {
        if (-not (Test-Path -LiteralPath $script:backupsRootDir)) { New-Item -ItemType Directory -Force -Path $script:backupsRootDir | Out-Null }
        Start-Process -FilePath 'explorer.exe' -ArgumentList $script:backupsRootDir | Out-Null
    } catch { }
})
# ---------- «О проекте», ссылки, проверка обновлений ----------
function Test-NewerVersion([string]$latestTag, [string]$current) {
    try {
        $a = [regex]::Match([string]$latestTag, '\d+(\.\d+)+').Value
        $b = [regex]::Match([string]$current, '\d+(\.\d+)+').Value
        if ($a -and $b) { return ([version]$a -gt [version]$b) }
    } catch { }
    return $false
}

$script:updTask = $null
$script:updTimer = $null
$script:updSilent = $false

function Start-UpdateCheck([bool]$silent = $false) {
    if ($script:updTask -and -not $script:updTask.Finished) { return }
    $script:updSilent = $silent
    if (-not $silent -and $lblAboutStatus) {
        $lblAboutStatus.Text = 'Проверяю обновления на GitHub...'
        $lblAboutStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 140)
    }
    try {
        $script:updTask = [PzUI.PzTask]::StartUpdateCheck($script:githubRepo, $launcherVersion)
    } catch {
        $script:updTask = $null
        if (-not $silent) {
            $msg = 'Не удалось проверить обновления: ' + $_.Exception.Message
            if ($lblAboutStatus) {
                $lblAboutStatus.Text = $msg
                $lblAboutStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 190, 140)
            }
            [System.Windows.Forms.MessageBox]::Show($form, $msg, 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        }
        return
    }
    if (-not $script:updTimer) {
        $script:updTimer = New-Object System.Windows.Forms.Timer
        $script:updTimer.Interval = 150
        $script:updTimer.Add_Tick({
            try {
                $job = $script:updTask
                if (-not $job) { $script:updTimer.Stop(); return }
                if (-not $job.Finished) { return }
                $script:updTimer.Stop()
                $script:updTask = $null
                $silent = $script:updSilent
                if ($job.Success) {
                    $tag = [string]$job.ResultPath
                    $url = [string]$job.ResultExtra
                    if (-not $url) { $url = $script:releasesUrl }
                    if (Test-NewerVersion $tag $launcherVersion) {
                        $msg = "Доступно обновление: $tag (у тебя v$launcherVersion)."
                        if ($lblAboutStatus) {
                            $lblAboutStatus.Text = $msg + "`r`nСкачать: $url"
                            $lblAboutStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 140)
                        }
                        if ($lblUpdateMain) {
                            $lblUpdateMain.Text = "Доступно обновление $tag — нажми «Проверить обновления», чтобы скачать."
                            $lblUpdateMain.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 140)
                        }
                        if (-not $silent) {
                            $r = [System.Windows.Forms.MessageBox]::Show($form, $msg + "`r`n`r`nОткрыть страницу релиза в браузере?", 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Information)
                            if ($r -eq [System.Windows.Forms.DialogResult]::Yes) { try { Start-Process -FilePath $url | Out-Null } catch { } }
                        }
                    } else {
                        $msg = "Установлена последняя версия: v$launcherVersion."
                        if ($lblAboutStatus) {
                            $lblAboutStatus.Text = $msg
                            $lblAboutStatus.ForeColor = [System.Drawing.Color]::FromArgb(160, 220, 150)
                        }
                        if ($lblUpdateMain) { $lblUpdateMain.Text = '' }
                        if (-not $silent) {
                            [System.Windows.Forms.MessageBox]::Show($form, $msg, 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                        }
                    }
                } else {
                    if (-not $silent) {
                        $msg = 'Не удалось проверить обновления: ' + [string]$job.ErrorText
                        if ($lblAboutStatus) {
                            $lblAboutStatus.Text = $msg
                            $lblAboutStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 190, 140)
                        }
                        [System.Windows.Forms.MessageBox]::Show($form, $msg + "`r`nПроверь подключение к интернету.", 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                    }
                }
            } catch { }
        })
    }
    $script:updTimer.Start()
}

$btnAbout.Add_Click({ Show-Page 'about' })
$btnReport.Add_Click({ try { Start-Process -FilePath $script:issuesUrl | Out-Null } catch { } })
$btnUpdates.Add_Click({
    Show-Page 'about'
    Start-UpdateCheck $false
})
$btnAboutBack.Add_Click({ Show-Page 'main' })
$btnFxBack.Add_Click({ Show-Page 'main' })
$btnEffects.Add_Click({ Show-Page 'effects' })
$chkFxBubbles.Add_CheckedChanged({
    $script:effectBubbles = [bool]$chkFxBubbles.Checked
    try { $script:bubbleField.SetBubblesOn([bool]$chkFxBubbles.Checked); $backdrop.Invalidate($true) } catch { }
    Set-LauncherCfgValue 'effectBubbles' $(if ($chkFxBubbles.Checked) { '1' } else { '0' })
})
$chkFxOuro.Add_CheckedChanged({
    $script:effectOuroboros = [bool]$chkFxOuro.Checked
    Set-LauncherCfgValue 'effectOuroboros' $(if ($chkFxOuro.Checked) { '1' } else { '0' })
})
$chkFxSlide.Add_CheckedChanged({
    $script:effectTabSlide = [bool]$chkFxSlide.Checked
    Set-LauncherCfgValue 'effectTabSlide' $(if ($chkFxSlide.Checked) { '1' } else { '0' })
})
$btnAboutGithub.Add_Click({ try { Start-Process -FilePath $script:repoUrl | Out-Null } catch { } })
$btnAboutIssues.Add_Click({ try { Start-Process -FilePath $script:issuesUrl | Out-Null } catch { } })
$btnAboutDiscuss.Add_Click({ try { Start-Process -FilePath $script:discussionsUrl | Out-Null } catch { } })
$btnAboutLatest.Add_Click({ try { Start-Process -FilePath $script:releasesUrl | Out-Null } catch { } })
$btnAboutCheck.Add_Click({ Start-UpdateCheck $false })
$btnAboutDiscord.Add_Click({
    if ($script:discordInvite) {
        try { Start-Process -FilePath $script:discordInvite | Out-Null } catch { }
    } else {
        [System.Windows.Forms.MessageBox]::Show($form, "Ссылка на Discord пока не задана.`r`nВпиши в server-config.ini строку:`r`ndiscordInvite=https://discord.gg/...", 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    }
})
# ---------- фоновые операции с бэкапами (не вешают окно) ----------
$script:bgTask = $null
$script:bgKind = ''
$script:bgName = ''
$script:bgPollTimer = $null

function Set-BackupBusy([bool]$busy) {
    foreach ($b in @($btnBkRestore, $btnBkKeep, $btnBkNow, $btnBkDelete, $btnBkRefresh, $btnBkBack)) {
        if ($b) { $b.Enabled = (-not $busy) }
    }
}

function Get-UniquePath([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return $path }
    $dir = Split-Path -Parent $path
    $base = [IO.Path]::GetFileNameWithoutExtension($path)
    $ext = [IO.Path]::GetExtension($path)
    $n = 1
    while (Test-Path -LiteralPath (Join-Path $dir ("{0}_{1}{2}" -f $base, $n, $ext))) { $n++ }
    return (Join-Path $dir ("{0}_{1}{2}" -f $base, $n, $ext))
}

function Start-BackupPoll {
    if (-not $script:bgPollTimer) {
        $script:bgPollTimer = New-Object System.Windows.Forms.Timer
        $script:bgPollTimer.Interval = 120
        $script:bgPollTimer.Add_Tick({
            try {
                $job = $script:bgTask
                if (-not $job) { $script:bgPollTimer.Stop(); return }
                if (-not $job.Finished) {
                    $st = [string]$job.StatusText
                    if ($st) {
                        $line = $st + '  Меню не закрывай — идёт работа...'
                        if ($lblBkStatus.Text -ne $line) {
                            $lblBkStatus.Text = $line
                            $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 140)
                        }
                    }
                    return
                }
                $script:bgPollTimer.Stop()
                $kind = $script:bgKind
                $name = $script:bgName
                $path = [string]$job.ResultPath
                $ok = [bool]$job.Success
                $err = [string]$job.ErrorText
                $script:bgTask = $null
                $script:bgKind = ''
                $script:bgName = ''
                Set-BackupBusy $false
                if ($ok) {
                    if ($kind -eq 'restore') {
                        Update-BackupsList
                        Update-MainInfo
                        $lblBkStatus.Text = "Мир восстановлен из «$name» ($(Get-Date -Format HH:mm:ss)). Запусти сервер заново."
                        $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(160, 220, 150)
                    } else {
                        Update-BackupsList
                        for ($i = 0; $i -lt $script:backupItems.Count; $i++) {
                            if ($script:backupItems[$i].Path -eq $path) { $script:bkList.SelectedIndex = $i; break }
                        }
                        if ($kind -eq 'keepcopy') {
                            $lblBkStatus.Text = 'Закреплено навсегда: ' + $path
                        } else {
                            $lblBkStatus.Text = 'Вечный бэкап создан: ' + $path
                            Update-MainInfo
                        }
                        $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(160, 220, 150)
                    }
                } else {
                    $what = 'сделать вечный бэкап'
                    if ($kind -eq 'restore') { $what = 'восстановить мир из бэкапа' }
                    elseif ($kind -eq 'keepcopy') { $what = 'закрепить бэкап' }
                    $msg = ('Не удалось {0}: {1}' -f $what, $err)
                    if ($kind -eq 'restore') { $msg += "`r`nПроверь, что сервер остановлен и архив не повреждён." }
                    $lblBkStatus.Text = $msg
                    $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 190, 140)
                    [System.Windows.Forms.MessageBox]::Show($form, $msg, 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                }
            } catch { }
        })
    }
    $script:bgPollTimer.Start()
}

function Start-RestoreBackupAsync([string]$zipPath, [string]$displayName) {
    if ($script:bgTask -and -not $script:bgTask.Finished) { return }
    $safety = ''
    if (Test-Path -LiteralPath $script:serverWorldDir) {
        if (-not (Test-Path -LiteralPath $script:manualBackupDir)) { New-Item -ItemType Directory -Force -Path $script:manualBackupDir | Out-Null }
        $stamp = (Get-Date).ToString('yyyy-MM-dd_HH-mm-ss')
        $safety = Get-UniquePath (Join-Path $script:manualBackupDir ("{0}_world_{1}.zip" -f $serverName, $stamp))
    }
    $script:bgKind = 'restore'
    $script:bgName = $displayName
    $lblBkStatus.Text = 'Восстанавливаю мир из бэкапа...'
    $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 140)
    Set-BackupBusy $true
    try {
        $script:bgTask = [PzUI.PzTask]::StartRestore($zipPath, $script:serverWorldDir, $serverName, $safety)
        Start-BackupPoll
    } catch {
        $script:bgTask = $null
        Set-BackupBusy $false
        $msg = 'Не удалось запустить восстановление: ' + $_.Exception.Message
        $lblBkStatus.Text = $msg
        [System.Windows.Forms.MessageBox]::Show($form, $msg, 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
    }
}

function New-KeepBackupPath([string]$label) {
    if (-not (Test-Path -LiteralPath $script:keepBackupDir)) { New-Item -ItemType Directory -Force -Path $script:keepBackupDir | Out-Null }
    $stamp = (Get-Date).ToString('yyyy-MM-dd_HH-mm-ss')
    $base = ''
    if ($label) { $base = ($label -replace '[^\p{L}\p{Nd}_\-]+', '_').Trim('_') }
    if (-not $base) { $base = "{0}_keep_{1}" -f $serverName, $stamp }
    if ($base -notmatch '\.zip$') { $base = $base + '.zip' }
    $zip = Join-Path $script:keepBackupDir $base
    $n = 1
    while (Test-Path -LiteralPath $zip) {
        $zip = Join-Path $script:keepBackupDir (([IO.Path]::GetFileNameWithoutExtension($base)) + "_$n.zip")
        $n++
    }
    return $zip
}

function Start-KeepBackupAsync([string]$label) {
    if ($script:bgTask -and -not $script:bgTask.Finished) { return }
    if (-not (Test-Path -LiteralPath $script:serverWorldDir)) {
        [System.Windows.Forms.MessageBox]::Show($form, "Мира сервера нет — бэкапить нечего:`r`n$($script:serverWorldDir)", 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        return
    }
    try {
        $zip = New-KeepBackupPath $label
        $script:bgKind = 'keep'
        $script:bgName = [IO.Path]::GetFileName($zip)
        $lblBkStatus.Text = 'Создаю вечный бэкап мира...'
        $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 140)
        Set-BackupBusy $true
        $script:bgTask = [PzUI.PzTask]::StartBackup($script:serverWorldDir, $zip)
        Start-BackupPoll
    } catch {
        $script:bgTask = $null
        Set-BackupBusy $false
        $msg = 'Не удалось сделать вечный бэкап: ' + $_.Exception.Message
        $lblBkStatus.Text = $msg
        [System.Windows.Forms.MessageBox]::Show($form, $msg, 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
    }
}

function Start-KeepCopyAsync([string]$srcPath, [string]$srcName) {
    if ($script:bgTask -and -not $script:bgTask.Finished) { return }
    try {
        if (-not (Test-Path -LiteralPath $script:keepBackupDir)) { New-Item -ItemType Directory -Force -Path $script:keepBackupDir | Out-Null }
        $stamp = (Get-Date).ToString('yyyy-MM-dd_HH-mm-ss')
        $base = [IO.Path]::GetFileNameWithoutExtension($srcName)
        $dest = Get-UniquePath (Join-Path $script:keepBackupDir ("{0}_keep_{1}.zip" -f $base, $stamp))
        $script:bgKind = 'keepcopy'
        $script:bgName = [IO.Path]::GetFileName($dest)
        $lblBkStatus.Text = 'Копирую бэкап в вечные...'
        $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 140)
        Set-BackupBusy $true
        $script:bgTask = [PzUI.PzTask]::StartCopyFile($srcPath, $dest)
        Start-BackupPoll
    } catch {
        $script:bgTask = $null
        Set-BackupBusy $false
        [System.Windows.Forms.MessageBox]::Show($form, ('Не удалось закрепить бэкап: ' + $_.Exception.Message), 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
    }
}
$btnBkRestore.Add_Click({
    if ($script:bgTask -and -not $script:bgTask.Finished) { return }
    if (-not (Assert-ServerStopped 'восстанавливать мир из бэкапа')) { return }
    $it = Get-SelectedBackupItem
    if (-not $it) { [System.Windows.Forms.MessageBox]::Show($form, 'Выбери бэкап в списке.', 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null; return }
    $r = [System.Windows.Forms.MessageBox]::Show($form, "Восстановить мир из бэкапа?`r`n`r`n$($it.Name)`r`n$($it.Path)`r`n`r`nТекущий мир сначала сохранится в Zomboid\backups\manual, затем будет заменён содержимым архива (вместе с персонажами players.db).`r`n`r`nВосстановление идёт в фоне: окно не зависает, статус — внизу.", 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($r -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    Start-RestoreBackupAsync $it.Path $it.Name
})
$btnBkKeep.Add_Click({
    if ($script:bgTask -and -not $script:bgTask.Finished) { return }
    $it = Get-SelectedBackupItem
    if (-not $it) { [System.Windows.Forms.MessageBox]::Show($form, 'Выбери бэкап в списке.', 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null; return }
    if ($it.Kind -eq 'keep') {
        $lblBkStatus.Text = 'Этот бэкап уже вечный — он лежит в Zomboid\backups\keep и не удаляется системой.'
        $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 210, 130)
        return
    }
    Start-KeepCopyAsync $it.Path $it.Name
})
$btnBkNow.Add_Click({
    if ($script:bgTask -and -not $script:bgTask.Finished) { return }
    if (-not (Assert-ServerStopped 'делать вечный бэкап')) { return }
    $stamp = (Get-Date).ToString('yyyy-MM-dd_HH-mm-ss')
    $defName = "{0}_keep_{1}" -f $serverName, $stamp
    $inp = Read-Prompt 'Вечный бэкап' "Название бэкапа (можно оставить как есть). Он сохранится в Zomboid\backups\keep и не будет удалён автоматически.`r`n`r`nСервер должен быть остановлен." $defName
    if (-not $inp) { return }
    Start-KeepBackupAsync $inp
})
$btnBkDelete.Add_Click({
    $it = Get-SelectedBackupItem
    if (-not $it) { [System.Windows.Forms.MessageBox]::Show($form, 'Выбери бэкап в списке.', 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null; return }
    if ($it.Kind -eq 'auto') {
        [System.Windows.Forms.MessageBox]::Show($form, "Автобэкапы сервер хранит сам (последние $backupsCount шт.) и сам удаляет старые. Если этот нужен — нажми «Закрепить навсегда».", 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        return
    }
    $r = [System.Windows.Forms.MessageBox]::Show($form, "Удалить бэкап?`r`n$($it.Path)`r`n`r`nЭто НЕОБРАТИМО.", 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($r -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    try {
        Remove-Item -LiteralPath $it.Path -Force -ErrorAction Stop
        Update-BackupsList
        $lblBkStatus.Text = 'Бэкап удалён: ' + $it.Name
        $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 210, 130)
    } catch {
        [System.Windows.Forms.MessageBox]::Show($form, ('Не удалось удалить бэкап: ' + $_.Exception.Message), 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
    }
})

Update-MainInfo
if ($Backups) { Show-Page 'backups' } else { Show-Page 'main' }

# ---------- анимация фона ----------
$script:animTimer = New-Object System.Windows.Forms.Timer
$script:animTimer.Interval = 15
$script:animSw = [System.Diagnostics.Stopwatch]::StartNew()
$script:animTimer.Add_Tick({
    $dt = [float]$script:animSw.Elapsed.TotalSeconds
    $script:animSw.Restart()
    try {
        if ($script:effectBubbles) {
            $script:bubbleField.Update($dt)
            $backdrop.Invalidate($true)
        }
    } catch { }
})
$form.Add_Shown({
    $script:animSw.Restart()
    try { $script:bubbleField.SetBubblesOn([bool]$script:effectBubbles) } catch { }
    $script:animTimer.Start()
    try { Start-UpdateCheck $true } catch { }
})
$form.Add_FormClosing({
    param($s, $e)
    if ($script:bgTask -and -not $script:bgTask.Finished) {
        $e.Cancel = $true
        [System.Windows.Forms.MessageBox]::Show($form, 'Идёт операция с бэкапом — дождись окончания, окно не закрывай.', 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    }
})
$form.Add_FormClosed({
    try { $script:animTimer.Stop() } catch { }
})

[void]$form.ShowDialog()

if ($script:pendingAction -eq 'start') {
    $launcher = Join-Path $scriptDir 'Start-PZServer.ps1'
    if (Test-Path -LiteralPath $launcher) {
        $psArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $launcher)
        if ($ConfigFile) { $psArgs += @('-ConfigFile', $ConfigFile) }
        $argStr = ($psArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
        Start-Process -FilePath 'powershell.exe' -ArgumentList $argStr -WorkingDirectory $scriptDir | Out-Null
    }
}
