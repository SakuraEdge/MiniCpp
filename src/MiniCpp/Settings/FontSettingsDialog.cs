using System;
using System.Collections.Generic;
using System.Drawing;
using System.Windows.Forms;

namespace MiniCpp {
    internal sealed class FontSettingsDialog : Form {
        sealed class Choice {
            internal string Name, Label;
            public override string ToString() { return Label; }
        }

        readonly ComboBox ui = Picker("全局字体"), code = Picker("英文代码与行号");
        readonly NumericUpDown[] sizes = new NumericUpDown[FontSettings.Keys.Length];
        readonly Label chinese = Sample("中文预览：处理结果");
        readonly Label english = Sample("int sum = 1024;");

        static ComboBox Picker(string label) {
            return new ComboBox { AccessibleName=label, DropDownStyle=ComboBoxStyle.DropDownList,
                Width=224, Dock=DockStyle.Fill, MaxDropDownItems=12, IntegralHeight=false,
                AutoCompleteSource=AutoCompleteSource.ListItems, AutoCompleteMode=AutoCompleteMode.SuggestAppend };
        }
        static Label Sample(string text) {
            return new Label { Text=text, Dock=DockStyle.Fill, Height=36, Margin=Padding.Empty,
                TextAlign=ContentAlignment.MiddleCenter, AutoEllipsis=true };
        }
        static Label Caption(string text) {
            return new Label { Text=text, AutoSize=true, Anchor=AnchorStyles.Left, Margin=new Padding(0,5,18,5) };
        }

        internal FontSettingsDialog(Preferences prefs) {
            Text="字体与字号";
            Font=Ui.TextFont;
            AutoScaleDimensions=new SizeF(96,96);
            AutoScaleMode=AutoScaleMode.Dpi;
            StartPosition=FormStartPosition.CenterParent;
            FormBorderStyle=FormBorderStyle.FixedDialog;
            MaximizeBox=MinimizeBox=ShowInTaskbar=false;
            AutoSize=true;
            AutoSizeMode=AutoSizeMode.GrowAndShrink;

            var body=new TableLayoutPanel { AutoSize=true, ColumnCount=3, Padding=new Padding(16) };
            body.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            body.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));
            body.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            int row=0;
            foreach(var picker in new[]{ui,code}) {
                body.Controls.Add(Caption(picker.AccessibleName),0,row);
                body.Controls.Add(picker,1,row++);
                body.SetColumnSpan(picker,2);
            }
            var preview=new TableLayoutPanel { AutoSize=true, ColumnCount=1, Dock=DockStyle.Fill,
                Padding=new Padding(6), Margin=new Padding(0,10,0,10) };
            preview.Controls.Add(chinese);
            preview.Controls.Add(english);
            body.Controls.Add(preview,0,row++);
            body.SetColumnSpan(preview,3);
            for(int i=0;i<sizes.Length;i++) {
                sizes[i]=new NumericUpDown { AccessibleName=FontSettings.Labels[i], Minimum=FontSettings.Minimum,
                    Maximum=FontSettings.Maximum, Value=prefs.FontSizes[i], Width=68, Anchor=AnchorStyles.Right };
                body.Controls.Add(Caption(FontSettings.Labels[i]),0,row);
                body.Controls.Add(sizes[i],1,row);
                body.Controls.Add(new Label { Text="pt", AutoSize=true, Anchor=AnchorStyles.Left },2,row++);
            }
            var actions=new FlowLayoutPanel { AutoSize=true, Anchor=AnchorStyles.Right, WrapContents=false, Margin=new Padding(0,12,0,0) };
            var reset=new Button { Text="恢复默认", AutoSize=true };
            var ok=new Button { Text="确定", AutoSize=true, DialogResult=DialogResult.OK };
            var cancel=new Button { Text="取消", AutoSize=true, DialogResult=DialogResult.Cancel };
            actions.Controls.AddRange(new Control[]{reset,ok,cancel});
            body.Controls.Add(actions,0,row);
            body.SetColumnSpan(actions,3);
            Controls.Add(body);
            AcceptButton=ok;
            CancelButton=cancel;
            Theme.Dialog(this);
            preview.BackColor=chinese.BackColor=english.BackColor=Theme.Current.Paper;
            HandleCreated+=(s,e)=>Theme.CaptionTheme(this,Theme.Current.Amount>=.5);

            // Show local names, but persist an identifier independent of Windows' display language.
            var choices=new List<Choice>();
            foreach(var family in FontFamily.Families) {
                using(family) {
                    if(family.Name.StartsWith("@") || !family.IsStyleAvailable(FontStyle.Regular)) continue;
                    choices.Add(new Choice { Name=family.GetName(1033), Label=family.GetName(2052) });
                }
            }
            choices.Sort((a,b)=>string.Compare(a.Label,b.Label,StringComparison.CurrentCultureIgnoreCase));
            ui.Items.AddRange(choices.ToArray());
            code.Items.Add(new Choice { Name="", Label="跟随全局字体" });
            code.Items.AddRange(choices.ToArray());
            SelectFonts(prefs.UiFont,prefs.CodeFont);
            ui.SelectedIndexChanged+=Preview;
            code.SelectedIndexChanged+=Preview;
            sizes[0].ValueChanged+=Preview;
            sizes[FontSettings.Source].ValueChanged+=Preview;
            reset.Click+=(s,e)=>{
                SelectFonts(FontSettings.DefaultUi,FontSettings.DefaultCode);
                for(int i=0;i<sizes.Length;i++) sizes[i].Value=FontSettings.Defaults[i];
            };
            Preview(this,EventArgs.Empty);
        }

        void SelectFonts(string global, string latin) {
            foreach(Choice item in ui.Items) if(item.Name==global) ui.SelectedItem=item;
            foreach(Choice item in code.Items) if(item.Name==latin) code.SelectedItem=item;
            if(ui.SelectedIndex<0) ui.SelectedIndex=0;
            if(code.SelectedIndex<0) code.SelectedIndex=0;
        }

        void Preview(object sender, EventArgs args) {
            if(ui.SelectedIndex<0 || code.SelectedIndex<0) return;
            string global=((Choice)ui.SelectedItem).Name, latin=((Choice)code.SelectedItem).Name;
            SetSample(chinese,global,(int)sizes[0].Value);
            SetSample(english,latin==""?global:latin,(int)sizes[FontSettings.Source].Value);
        }

        static void SetSample(Label label, string family, int points) {
            var old=label.Tag as Font;
            if(old!=null && old.FontFamily.GetName(1033)==family && old.SizeInPoints==points) return;
            var font=new Font(family,points,FontStyle.Regular,GraphicsUnit.Point);
            label.Font=font;
            label.Tag=font;
            if(old!=null) old.Dispose();
        }

        internal void Apply(Preferences prefs) {
            prefs.UiFont=((Choice)ui.SelectedItem).Name;
            prefs.CodeFont=((Choice)code.SelectedItem).Name;
            for(int i=0;i<sizes.Length;i++) prefs.FontSizes[i]=(int)sizes[i].Value;
        }

        protected override void Dispose(bool disposing) {
            if(disposing) foreach(var label in new[]{chinese,english}) {
                var font=label.Tag as Font;
                if(font!=null) { label.Tag=null; font.Dispose(); }
            }
            base.Dispose(disposing);
        }
    }
}
