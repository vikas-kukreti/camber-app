            void Log(string s)=>File.AppendAllText("trace.txt",s+"\n");
            void Check(bool ok,string s){if(!ok)throw new Exception(s);}
            void Save(string name,FrameworkElement? el=null){
                el??=shell;if(el is Panel panel)panel.Background=Paper;el.UpdateLayout();
                var bmp=new System.Windows.Media.Imaging.RenderTargetBitmap((int)el.ActualWidth,(int)el.ActualHeight,96,96,PixelFormats.Pbgra32);
                bmp.Render(el);
                var png=new System.Windows.Media.Imaging.PngBitmapEncoder();
                png.Frames.Add(System.Windows.Media.Imaging.BitmapFrame.Create(bmp));
                using var dest=File.Create(name+".png");png.Save(dest);
            }
            string Name(DependencyObject b)=>System.Windows.Automation.AutomationProperties.GetName(b);
            IEnumerable<DependencyObject> All(DependencyObject obj){
                yield return obj;
                foreach(var child in LogicalTreeHelper.GetChildren(obj).OfType<DependencyObject>())
                    foreach(var v in All(child))yield return v;
            }
            Rect Box(FrameworkElement el)=>el.TransformToAncestor(shell).TransformBounds(new Rect(el.RenderSize));
            System.Windows.Automation.Peers.AutomationPeer Peer(UIElement item)=>System.Windows.Automation.Peers.UIElementAutomationPeer.CreatePeerForElement(item);
            System.Windows.Automation.Provider.ISelectionItemProvider Selection(RadioButton item)=>
                (System.Windows.Automation.Provider.ISelectionItemProvider)Peer(item).GetPattern(System.Windows.Automation.Peers.PatternInterface.SelectionItem);
            RadioButton[] Choices(DependencyObject root,string purpose){
                var group=All(root).OfType<GroupBox>().Single(b=>Name(b)==purpose);
                var options=All(group).OfType<RadioButton>().ToArray();
                Check(Peer(group).GetName()==purpose&&options.Length>=3&&options.All(r=>Selection(r)!=null&&r.ActualHeight>=44&&r.ActualWidth>=44),"native radio group "+purpose);
                Log($"{Peer(group).GetAutomationControlType()} {purpose}: "+string.Join(", ",options.Select(r=>$"{Name(r)}={Selection(r).IsSelected}")));
                return options;
            }
            async Task Scale(double value){
                fixtureScale=value;
                PreferencesChanged(null,new Microsoft.Win32.UserPreferenceChangedEventArgs(Microsoft.Win32.UserPreferenceCategory.Accessibility));
                await Task.Delay(330);
                Check(TypeSize(10)==value*10,"scale propagation");
            }
            void Add(string title,int days=0){
                var parsed=ParseCapture(title,DayKey(DateTime.Today.AddDays(days)));
                Accept(Call(new {op="save",task=parsed}));
            }
            Add("Review proposal at 11:30pm 45m",-1);
            Add("Book the train 15m");
            Add("Design review 25m",1);
            var item=state!["tasks"]!.AsArray().OfType<JsonNode>().Single(v=>v["title"]!.ToString().StartsWith("Review"));
            Log(item.ToString());
            Log($"WPF tier {RenderCapability.Tier >> 16}, simulated appearance dark={Dark}, {SystemParameters.WorkArea}");
            async Task Backdrop(Grid pane,ScrollViewer scroll,string name,int expected){
                var clips=pane.Children.OfType<Grid>().Where(g=>Panel.GetZIndex(g)<0&&g.ClipToBounds).ToList();
                Check(clips.Count==expected,"clip count");
                scroll.ScrollToVerticalOffset(Math.Min(scroll.ScrollableHeight/2,195));await Task.Delay(260);
                var canvas=clips.Select(c=>(Border)c.Children[1]).ToList();
                foreach(var c in clips){
                    var sample=(Border)c.Children[0];var tint=(Border)c.Children[1];
                    Check(tint.Opacity==.5&&tint.Background==Paper&&!tint.IsHitTestVisible&&sample.IsVisible&&tint.IsVisible&&((System.Windows.Media.Effects.BlurEffect)sample.Effect).Radius==36,"50% canvas");
                    Log($"{name} 50% canvas {Paper.Color} over radius 36 {c.TranslatePoint(new Point(),pane)} {c.RenderSize}");
                }
                Save(name,pane);foreach(var c in canvas)c.Opacity=0;Save(name+"-blur-only",pane);
                foreach(var c in canvas)c.Opacity=.5;
                fixtureOpaque=true;ApplyAppearance();await Task.Delay(140);
                Check(canvas.All(c=>!c.IsVisible)&&CaptureFill.Opacity==1,"opaque");Save(name+"-opaque",pane);
                fixtureOpaque=false;ApplyAppearance();scroll.ScrollToTop();await Task.Delay(180);
                Check(CaptureFill.Opacity==.6,"capture");
            }
            {
                _=Dispatcher.InvokeAsync(async ()=>{
                    await Task.Delay(300);var win=OwnedWindows.OfType<Window>().Single(w=>w.IsVisible);var root=(Grid)win.Content;
                    var field=All(root).OfType<TextBox>().Single();var opts=Choices(root,Design.FocusDuration);
                    Check(field.Text=="45"&&Selection(opts[3]).IsSelected,"initial focus");
                    opts[3].Focus();Save("duration-focus",root);
                    field.Text="29";field.Focus();field.Select(0,1);await Scale(1.25);
                    Check(field.IsKeyboardFocused&&field.Text=="29"&&field.SelectionLength==1&&!opts.Any(o=>Selection(o).IsSelected),"custom focus");
                    Save("custom-duration",root);
                    Selection(opts[0]).Select();await Task.Delay(120);
                    Check(field.Text=="5"&&opts.Count(o=>Selection(o).IsSelected)==1,"UIA 5");
                    Log("Custom focus cleared choices, UIA select 5 passed");await Scale(1);win.Close();
                });
                ChooseDuration(item);
                _=Dispatcher.InvokeAsync(async ()=>{
                    await Task.Delay(340);var win=OwnedWindows.OfType<Window>().Single(w=>w.IsVisible);var root=(Grid)win.Content;
                    var field=All(root).OfType<TextBox>().First();var title=field.Text;var original=field.FontSize;
                    var opts=Choices(root,"Task estimate");
                    opts[1].Focus();
                    opts[1].RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice,PresentationSource.FromVisual(opts[1]),Environment.TickCount,Key.Enter){RoutedEvent=Keyboard.PreviewKeyDownEvent});
                    await Task.Delay(120);
                    Check(Selection(opts[1]).IsSelected&&opts.Count(o=>Selection(o).IsSelected)==1,"estimate Enter");
                    Save("estimate-enter",root);
                    var number=All(root).OfType<TextBox>().Single(t=>t.Text=="25");
                    number.Text="28";field.Text="Unsaved proposal";field.Focus();field.Select(1,3);
                    await Scale(2.25);Save("editor-enlarged",root);
                    Check(field.IsKeyboardFocused&&field.SelectedText=="nsa"&&field.Text=="Unsaved proposal"&&field.FontSize==original*2.25&&!opts.Any(o=>Selection(o).IsSelected),"live editor");
                    Log("Estimate Enter, custom 28 cleared selection; editor draft, selection and focus preserved at 225%");
                    await Scale(1);field.Text=title;number.Text="45";win.Close();
                });
                Editor(item);
                _=Dispatcher.InvokeAsync(async ()=>{
                    await Task.Delay(410);var win=settingsPage!;var root=(Grid)win.Content;
                    var opts=Choices(root,Design.BreakAfter);Selection(opts[0]).Select();await Task.Delay(700);
                    Check((int)state!["rest"]! ==0&&Selection(opts[0]).IsSelected&&opts.Count(o=>Selection(o).IsSelected)==1,"UIA Off");
                    opts[0].Focus();Save("settings-off",root);
                    await Scale(1.5);opts[1].Focus();Selection(opts[1]).Select();await Task.Delay(700);
                    Check((int)state!["rest"]! ==5&&Selection(opts[1]).IsSelected&&opts.Count(o=>Selection(o).IsSelected)==1,"UIA five");
                    Save("settings-five",root);Log("Break UIA Off then 5 persisted across live type change");
                    await Backdrop(root,root.Children.OfType<ScrollViewer>().Single(),"settings-scroll",1);
                    await Scale(1);win.Close();
                });
                Settings();
            }
            foreach(var title in new[]{"Return books","Call the team","Write tomorrow’s brief","Book a table","Confirm the reservation","Review sketches","Draft an outline","Read meeting notes","Water the plants","Collect supplies","Pick up the package","Schedule check-in"})Add(title);
            await Task.Delay(220);
            await Backdrop((Grid)viewport.Parent,viewport,"plan-scroll",2);
            Save("today");
            Accept(Call(new{op="start",target=item["id"],version=item["version"],minutes=45,today=Today}));
            await Task.Delay(260);
            Button DisclosureButton()=>All(rows).OfType<Planner.Components.TimerDisclosure>().Single();
            Button MoveButton()=>All(rows).OfType<Button>().Single(b=>Name(b).StartsWith("Move to today:"));
            var action=DisclosureButton();
            Check(action.Focusable&&action.Focus()&&Name(action).Contains("Expand timer")&&!taskButtons[0].IsAncestorOf(action),"disclosure focus");
            var bounds=Box(action);var move=Box(MoveButton());
            Check(bounds.Height>=44&&bounds.Left-move.Right>=11.9,"gap");
            Log($"{Name(action)} {bounds} schedule {move} gap {bounds.Left-move.Right}");Save("active-keyboard");
            await Task.Delay(5100);Accept(Call(new{op="read"}));await Task.Delay(330);
            action=DisclosureButton();
            Check(Phase(session!)==Design.Focusing&&Box(action)==bounds&&Box(MoveButton())==move,"phase size changed");
            action.Focus();Save("active-focus");
            var invoke=(System.Windows.Automation.Provider.IInvokeProvider)Peer(action).GetPattern(System.Windows.Automation.Peers.PatternInterface.Invoke);
            invoke.Invoke();await Task.Delay(490);Check(overlay!=null,"expand via UIA");Save("active-expanded",overlay!);
            overlay!.Close();await Task.Delay(420);
            Log("UIA Invoke expanded timer, independent edit and schedule");
            captureTitle.Text="Unsaved proposal";captureTitle.Focus();captureTitle.Select(2,4);
            var activeId=session!["id"]!.ToString();var end=(long)session["end"]!;var before=Remaining(session);var initial=captureTitle.FontSize;
            updateSidebar!(1672);
            foreach(var value in new[]{1.0,1.25,1.5,2.25,1.0}){
                await Scale(value);
                Save("type-"+(int)(value*100));
                Check(captureTitle.IsKeyboardFocused&&captureTitle.Text=="Unsaved proposal"&&captureTitle.SelectedText=="save"&&captureTitle.FontSize==initial*value,"quick draft");
                Check(session!["id"]!.ToString()==activeId&&(long)session["end"]! ==end&&action==DisclosureButton(),"preserve task");
                var count=All(sidebar).OfType<TextBlock>().Single(t=>t.Text=="999+");
                var label=All(sidebar).OfType<TextBlock>().Single(t=>t.Text=="Suggestions");
                var icon=All(sidebar).OfType<Button>().Single(b=>Name(b).StartsWith("Open Inbox"));
                var glyph=All(icon).OfType<System.Windows.Shapes.Path>().Single();
                string ContentText(TextBlock t)=>new System.Windows.Documents.TextRange(t.ContentStart,t.ContentEnd).Text;
                var meta=All(taskButtons[0]).OfType<TextBlock>().Single(t=>ContentText(t).Contains("Yesterday"));
                Log($"Live {value}x label {label.FontSize:F2} {Box(label)} count {Box(count)} icon {Box(glyph)} phase {Box(action)} metadata {ContentText(meta)} {Box(meta)}, clock {clockDigits.Text}");
                Check(label.ActualHeight<label.FontSize*1.6&&count.ActualHeight<count.FontSize*1.6&&Box(count).Left>=Box(glyph).Right+2,"sidebar");
                Check(ContentText(meta).Contains("23:30")&&meta.TextTrimming==TextTrimming.None&&meta.TextWrapping==TextWrapping.Wrap,"schedule metadata");
            }
            Check(Remaining(session!)<before-1000,"timer continued");
            Log("Quick draft, caret selection, focus, action identity and running deadline preserved");
            captureTitle.Clear();
            var frame=Width-shell.ActualWidth;
            foreach(int client in new[]{609,610,699,700,735,740,746,747,899,900,1099,1100,1340}){
                Width=frame+client;await Task.Delay(200);
                var actual=shell.ActualWidth;
                var side=actual<700?106:actual<900?187:actual<1100?221:240;
                Check(side==sidebar.ActualWidth&&viewport.ActualWidth<=840,"sidebar width");
                var size=timerRow.Child.RenderSize;
                Log($"client {actual}, sidebar {side}, reading {viewport.ActualWidth}, player {size}");
                Check((size.Height>90)==(viewport.ActualWidth<472),"player breakpoint");
                Save($"client-{client}");
            }
            Width=580;Height=715;await Scale(2.25);
            action.Focus();action.BringIntoView();await Task.Delay(200);Save("narrow-focus");
            await Scale(1);Width=1113;Height=790;await Task.Delay(300);
            var old=Box(MoveButton());var reserved=Box(action);Save("wide-focus");
            Accept(Call(new{op="pause",target=session!["id"]}));await Task.Delay(300);
            Check(old==Box(MoveButton())&&reserved==Box(DisclosureButton()),"pause anchor");
            Save("wide-pause");Log($"Pause unchanged schedule {old} expand {reserved}");
            Navigate(Page.Upcoming);await Task.Delay(200);toggleMonth!();await Task.Delay(350);await Scale(2.25);Save("calendar-live");await Scale(1);
