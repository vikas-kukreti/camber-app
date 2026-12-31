void Log(string s)=>File.AppendAllText("trace.txt",s+"\n");
            Log($"Hosted Windows, {SystemParameters.PrimaryScreenWidth}x{SystemParameters.PrimaryScreenHeight}, dark={Dark}, HighContrast={SystemParameters.HighContrast}");
            // The two hosted processes share a user profile. Exercise the
            // persisted hidden state, then begin the next set with time shown.
            if(hideTime){Log("Restored hidden time on launch");ToggleTime();}
            int failures=0;
            void Check(bool value,string msg){if(!value){Log("FAIL "+msg);failures++;}}
            Rect? fixedSearch=null;
            void CheckHeader(string label,bool compare=false){
                var title=All(header).OfType<TextBlock>().First(b=>b.IsVisible);
                var search=All(header).OfType<Button>().Single(b=>Name(b)==Design.SearchTasks);
                var a=Box(title);var b=Box(search);
                Check(title.FontSize==TypeSize(24)&&title.Foreground==Ink,"title size/ink "+label);
                Check(All(header).OfType<Button>().Where(btn=>btn.IsVisible).All(btn=>btn.ActualHeight>=44&&btn.ActualWidth>=44),"command targets "+label);
                if(compare){
                    fixedSearch??=b;
                    Check(b==fixedSearch,"search anchored "+label);
                }
                if(page==Page.Today&&!inSettings){
                    var date=((StackPanel)title.Parent).Children.OfType<TextBlock>().Last();
                    var d=Box(date);
                    Log($"Geometry {label}: heading={a} date={d} search={b} task={Box(rows).Y}");
                    Check(d.X==a.X&&d.Top-a.Bottom==2&&date.FontSize==TypeSize(14)&&date.Foreground==Muted,"date below heading "+label);
                    Check(d.Height<TypeSize(22),"single-line date "+label);
                    if(fixtureScale==1){
                        Check(Box(rows).Y>=74&&Box(rows).Y<=76,"first task "+label);
                        Check(Math.Abs((b.Top+b.Bottom-a.Top-d.Bottom)/2)<=1,"centered toolbar "+label);
                    }
                }else Log($"Geometry {label}: heading={a} search={b}");
            }
            string Name(DependencyObject b)=>System.Windows.Automation.AutomationProperties.GetName(b);
            string ContentText(TextBlock t)=>new System.Windows.Documents.TextRange(t.ContentStart,t.ContentEnd).Text;
            IEnumerable<DependencyObject> All(DependencyObject obj){
                yield return obj;
                foreach(var child in LogicalTreeHelper.GetChildren(obj).OfType<DependencyObject>())
                    foreach(var v in All(child))yield return v;
            }
            Rect Box(FrameworkElement el,FrameworkElement? root=null)=>el.TransformToAncestor(root??shell).TransformBounds(new Rect(el.RenderSize));
            void SidebarCheck(int width,bool verbose=false){
                var items=All(sidebar).OfType<Planner.Components.NavigationItem>().ToList();
                var expected=width<700?80:width<900?187:width<1100?221:240;
                Check(items.Count==6&&sidebar.ActualWidth==expected&&items.Count(it=>Name(it).Contains(", selected"))==1,"sidebar "+width);
                foreach(var it in items){
                    var bounds=Box(it);
                    var icon=Box(All(it).OfType<System.Windows.Shapes.Path>().Single());
                    var target=Name(it);
                    if(verbose)Log($"Rail {width} item={target} tooltip={it.ToolTip} box={bounds} icon={icon}");
                    Check(bounds.Width>=44&&bounds.Height>=44&&bounds.X>=0&&bounds.Right<=expected&&!string.IsNullOrWhiteSpace(target)&&it.ToolTip!=null,"full target "+target);
                    if(width<700)Check(Math.Abs(icon.X+icon.Width/2-40)<=1&&Math.Abs(bounds.X+bounds.Width/2-40)<=1&&
                        bounds.Width==44&&bounds.Height==44&&!All(it).OfType<TextBlock>().Any(t=>t.IsVisible),"centered "+target);
                }
                Check(Name(items[4])=="Suggestions for Today"&&items[4].ToolTip.ToString()==Name(items[4]),"suggestions tooltip");
            }
            void Snap(string name,FrameworkElement? el=null){
                el??=shell;el.UpdateLayout();
                var bmp=new System.Windows.Media.Imaging.RenderTargetBitmap((int)el.ActualWidth,(int)el.ActualHeight,96,96,PixelFormats.Pbgra32);
                var canvas=new DrawingVisual();using(var dc=canvas.RenderOpen())dc.DrawRectangle(Paper,null,new Rect(el.RenderSize));bmp.Render(canvas);
                bmp.Render(el);var png=new System.Windows.Media.Imaging.PngBitmapEncoder();
                png.Frames.Add(System.Windows.Media.Imaging.BitmapFrame.Create(bmp));
                using var dest=File.Create(name+".png");png.Save(dest);
            }
            async Task Resize(int w,double scale=1,int height=700){
                shell.Width=w;shell.Height=height;
                fixtureScale=scale;ApplyAppearance();await Task.Delay(210);shell.UpdateLayout();
            }
            JsonNode ParseCapture(string title,string day)=>Call(new{op="parseCapture",title,day,today=Today});
            void Add(string title,string date){
                var parsed=ParseCapture(title,date);
                Accept(Call(new {op="save",task=parsed}));
            }
            Navigate(Page.Upcoming);await Resize(740);Snap("empty-upcoming");
            Check(calendarPanel.Child==null&&location.Overview&&All(rows).OfType<TextBlock>().Any(t=>t.Text=="No upcoming tasks"),"empty overview");
            Navigate(Page.Today);
            Add("Prepare an agenda for the design review 45m",Today);
            Add("Collect samples 15m","");
            Add("Confirm venue with the team","");
            Add("Book the train 15m",DayKey(DateTime.Today.AddDays(1)));
            var january=new DateTime(DateTime.Today.Year+1,1,9);
            Add("Call the team at 11:30pm 45m",DayKey(january));
            void PhaseFixture(int seconds=3600,bool paused=true,bool rest=false,bool count=false,bool prep=false,bool retained=false,bool notes=false,bool longNote=false){
                var next=state!.DeepClone();next["serial"]=(long)state["serial"]!+1;
                var s=next["session"]!;
                var now=DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()+(long)next["offset"]!;
                s["preparing"]=prep;s["resting"]=rest;s["pause"]=paused?now:null;
                s["start"]=prep?now+(paused?3000:5000):now-(count?seconds*1000L:rest||seconds==86400?0:1200000L);
                s["end"]=(prep?(long)s["start"]!:now)+seconds*1000L;s["countUp"]=count;
                s["remainingFocus"]=rest&&!retained?15:0;s["keepOpen"]=true;
                var task=next["tasks"]!.AsArray().OfType<JsonNode>().Single(t=>t["id"]!.ToString()==s["task"]!.ToString());
                task["resumeNote"]=notes?"Check the final cost estimates before sharing the proposal.":"";
                if(longNote)task["resumeNote"]=task["resumeNote"]!.ToString()+" Include a summary of the costs, project milestones and key dates for the design and engineering teams. Check the signed copy is attached.";
                task["subtasks"]=notes?JsonNode.Parse("""[{"title":"Review the budget with the team","done":false}]"""):new JsonArray();
                Accept(next);UpdateClock();
            }
            void Click(Button b) { b.Focus();b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));}
            void Escape() => RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice,PresentationSource.FromVisual(this),Environment.TickCount,Key.Escape){RoutedEvent=Keyboard.PreviewKeyDownEvent});
            void KeyStroke(byte key, bool ctrl=false,bool shift=false){
                if(ctrl)NativeKey(0x11,0,0,UIntPtr.Zero);
                if(shift)NativeKey(0x10,0,0,UIntPtr.Zero);
                NativeKey(key,0,0,UIntPtr.Zero);NativeKey(key,0,2,UIntPtr.Zero);
                if(shift)NativeKey(0x10,0,2,UIntPtr.Zero);
                if(ctrl)NativeKey(0x11,0,2,UIntPtr.Zero);
            }
            Activate();SetCursorPos(6,6);settingsItem.Focus();KeyStroke(0x33,true);await Task.Delay(270);
            Log($"Ctrl+3 selected {page} active={IsActive}");
            Check(location.Overview,"Ctrl+3 opens Upcoming");
            if(!location.Overview)Navigate(Page.Upcoming);
            void FocusCheck(string label,object expected){
                var current=Keyboard.FocusedElement as Button;
                Log($"{label}: focus={current?.Tag} name={(current==null?"":Name(current))} offset={viewport.VerticalOffset}");
                Check(current!=null&&current.IsVisible&&Equals(current.Tag,expected),"keyboard focus "+label);
                if(current==null||!current.IsVisible)return;
                var edge=(Border)current.Template.FindName("Focus",current);
                var ring=Box(edge);
                var target=Box(current);
                Check(edge.Opacity>=.8&&edge.BorderThickness.Left>=2&&target.Width>=44&&target.Height>=44,"visible focus "+label);
                if(Equals(expected,"Calendar month")||expected is DateTime){
                    var inside=expected is DateTime?Box((Grid)current.Content):Box(All(current).OfType<TextBlock>().First());
                    var gap=new[]{inside.Left-ring.Left,inside.Top-ring.Top,ring.Right-inside.Right,ring.Bottom-inside.Bottom};
                    Log($"Bounds {label}: target={target} ring={ring} inside={inside} clearance={gap.Min()-edge.BorderThickness.Left}");
                    Check(gap.Min()-edge.BorderThickness.Left>=3,"clear focus "+label);
                    Check(All(calendarPanel).OfType<Button>().Where(it=>it.IsVisible).All(it=>it.ActualWidth>=44&&it.ActualHeight>=44),"calendar targets "+label);
                }
            }
            foreach(var scale in new[]{1,2.25}){
                string suffix=scale==1?"":"-225";
                await Resize(scale==1?1100:564,scale);Snap("overview"+suffix);
                Check(calendarPanel.Child==null&&location.Overview&&addTask!.ToolTip!.ToString()!.StartsWith(Design.AddToTomorrow),"upcoming list");
                var choose=All(header).OfType<Button>().Single(b=>Name(b)==Design.ChooseDate);choose.Focus();
                KeyStroke(0x0D);await Task.Delay(230);
                Check(location.ChoosingDate&&location.Month&&calendarPanel.Child!=null&&rows.Children.Count==0,"Enter chooses month");
                if(!location.ChoosingDate){Click(choose);await Task.Delay(200);}
                Snap("choose"+suffix);
                FocusCheck("choose"+suffix,"Calendar month");
                KeyStroke(0x09);await Task.Delay(130);FocusCheck("tab-previous"+suffix,"Calendar previous");
                KeyStroke(0x09,shift:true);await Task.Delay(130);FocusCheck("tab-month"+suffix,"Calendar month");
                var date=DateTime.Today.AddDays(1);
                var dayButton=All(calendarPanel).OfType<Button>().Single(b=>Name(b)==date.ToLongDateString());
                dayButton.Focus();KeyStroke(0x0D);await Task.Delay(270);Snap("selected"+suffix);
                FocusCheck("selected"+suffix,date);
                Check(location.Agenda==date&&!location.Month,"calendar Enter restores week");
                KeyStroke(0x1B);await Task.Delay(240);Snap("back"+suffix);
                FocusCheck("back"+suffix,Design.ChooseDate);
                Check(location.Overview&&calendarPanel.Child==null,"Escape to overview");
                if(!location.Overview)AllUpcoming();
                KeyStroke(0x4D,true,true);await Task.Delay(380);Snap("month"+suffix);
                Check(location.ChoosingDate&&location.Month,"Ctrl+Shift+M month");
                KeyStroke(0x1B);await Task.Delay(230);FocusCheck("shortcut-back"+suffix,Design.ChooseDate);
                Check(location.Overview&&!location.Month,"Escape month to overview");
                Log($"Upcoming {scale}x keyboard date choose/select/back and month complete at {location}");
            }
            var tomorrowKey=DayKey(DateTime.Today.AddDays(1));
            var recurring=ParseCapture("Read the briefing at 9am 15m",tomorrowKey);
            recurring["repeat"]="daily";
            Accept(Call(new{op="save",task=recurring}));
            Add("Meet the design team at 11am 30m",tomorrowKey);
            for(int i=2;i<=6;i++) {
                var key=DayKey(DateTime.Today.AddDays(i));
                Add(new[]{"Confirm reservations","Prepare slides","Send the agenda","Collect feedback","Update the budget"}[i-2]+" 15m",key);
                Add(new[]{"Check in with Maya","Review the draft","Call the supplier","Meet the team","Review the schedule"}[i-2]+" at 2pm 30m",key);
            }
            foreach(var scale in new[]{1,2.25}){
                string suffix=scale==1?"":"-225";
                await Resize(scale==1?740:564,scale);viewport.ScrollToTop();await Task.Delay(220);
                Snap("populated"+suffix);
                Button Group(DateTime when)=>rows.Children.OfType<Button>().Single(b=>Equals(b.Tag,DayKey(when)));
                var tomorrowGroup=Group(DateTime.Today.AddDays(1));
                tomorrowGroup.Focus();await Task.Delay(140);Snap("tomorrow-focus"+suffix);
                FocusCheck("tomorrow-focus"+suffix,tomorrowKey);
                var tomorrowRing=Box((Border)tomorrowGroup.Template.FindName("Focus",tomorrowGroup));
                var labels=All(tomorrowGroup).OfType<TextBlock>().ToArray();
                var weekday=Box(labels[0]);var stamp=Box(labels[1]);
                Log($"Group layout {scale}: ring={tomorrowRing} weekday={weekday} date={stamp}");
                Check(weekday.X-tomorrowRing.X>=9&&weekday.Y-tomorrowRing.Y>=6&&stamp.Bottom<=tomorrowRing.Bottom-6&&
                    stamp.Height<TypeSize(22)&&(scale==1?stamp.X>weekday.Right:stamp.X==weekday.X&&stamp.Y>=weekday.Bottom),"group padding / wrap");
                var originDay=DateTime.Today.AddDays(3);
                var group=Group(originDay);
                var names=All(rows).OfType<Button>().Select(Name).ToList();
                Log("Populated "+string.Join(" | ",names.Take(12)));
                var idx=names.IndexOf(Name(group));
                Check(idx>=0&&Name(group).Contains("3 tasks, 1 hr planned")&&names[idx+1].Contains("Daily preview")&&
                    names[idx+2].Contains("Review the draft")&&names[idx+3].Contains("Prepare slides"),"group, preview and sort "+suffix);
                viewport.ScrollToVerticalOffset(Box(group).Top-Box(rows).Top-42);
                await Task.Delay(190);group.Focus();await Task.Delay(200);
                FocusCheck("group-before"+suffix,DayKey(originDay));
                var beforeOffset=viewport.VerticalOffset;
                var beforeBox=Box(group);
                Snap("group-before"+suffix);
                KeyStroke(0x0D);await Task.Delay(310);Snap("group-day"+suffix);
                Check(location.Agenda==originDay&&!location.Month,"group opens day");
                FocusCheck("group-day"+suffix,originDay);
                var allUpcoming=All(header).OfType<Button>().Single(b=>Name(b)=="All upcoming");
                allUpcoming.Focus();KeyStroke(0x0D);await Task.Delay(320);Snap("group-return"+suffix);
                FocusCheck("group-return"+suffix,DayKey(originDay));
                Check(location.Overview&&beforeOffset>0&&viewport.VerticalOffset==beforeOffset&&Box(Group(originDay))==beforeBox,"group restored "+suffix);
                var picker=All(header).OfType<Button>().Single(b=>Name(b)==Design.ChooseDate);
                picker.Focus();KeyStroke(0x0D);await Task.Delay(260);
                var browse=All(calendarPanel).OfType<Button>().Single(b=>Name(b)=="Next month");
                browse.Focus();KeyStroke(0x0D);await Task.Delay(300);Snap("browse"+suffix);
                FocusCheck("browse"+suffix,"Calendar next");
                KeyStroke(0x1B);await Task.Delay(260);Snap("cancel-return"+suffix);
                FocusCheck("cancel-return"+suffix,Design.ChooseDate);
                Check(location.Overview&&viewport.VerticalOffset==beforeOffset&&Box(Group(originDay))==beforeBox,"cancel restored "+suffix);
                Group(originDay).Focus();KeyStroke(0x4D,true,true);await Task.Delay(310);
                var targetDay=All(calendarPanel).OfType<Button>().Single(b=>Equals(b.Tag,originDay));
                targetDay.Focus();KeyStroke(0x0D);await Task.Delay(300);Snap("picker-day"+suffix);
                FocusCheck("picker-day"+suffix,originDay);
                KeyStroke(0x1B);await Task.Delay(280);Snap("shortcut-return"+suffix);
                FocusCheck("shortcut-return"+suffix,DayKey(originDay));
                Check(location.Overview&&viewport.VerticalOffset==beforeOffset&&Box(Group(originDay))==beforeBox,"shortcut restored "+suffix);
            }
            Navigate(Page.Today);
            foreach(string text in new[]{"Send project summary","Book the train 15m","Return books","Call home 15m","Review the budget","Work on presentation 30m","Get groceries","Drop off the package","Pick up supplies","Water plants","Plan the next review","Ask for feedback","Call the team","Schedule check-in","Read meeting notes","Write tomorrow's brief"})Add(text,Today);
            await Resize(640);SidebarCheck(640);Check(session==null&&!capturePanel.IsVisible&&captureTitle.Text=="","idle rail");Snap("today-rail-640");
            Add("Review proposal at 11:30pm 45m",DayKey(DateTime.Today.AddDays(-1)));
            await Resize(1100);Snap("today");Log($"header={Box(header)}, rows={Box(rows)}, sidebar={Box(sidebar)}");
            CheckHeader("wide");
            await Resize(900);Snap("medium");CheckHeader("medium");
            await Resize(740);Snap("default");CheckHeader("default");
            void NativeSidebar(string name) {
                var p=shell.PointToScreen(new Point(0,0));
                var q=shell.PointToScreen(new Point(740,500));
                Log($"Desktop {name} {p} to {q}, material={sidebar.Background}, tier={RenderCapability.Tier >> 16}, active={IsActive}");
                if(p.X<0 || p.Y<0 || q.X>SystemParameters.PrimaryScreenWidth || q.Y>SystemParameters.PrimaryScreenHeight) return;
                using var bitmap = new System.Drawing.Bitmap((int)(q.X-p.X),(int)(q.Y-p.Y));
                using (var graphics = System.Drawing.Graphics.FromImage(bitmap)) graphics.CopyFromScreen((int)p.X,(int)p.Y,0,0,bitmap.Size);
                bitmap.Save(name+".png", System.Drawing.Imaging.ImageFormat.Png);
            }
            NativeSidebar("desktop-regular");
            foreach(var y in new[]{1,3,8,18,0}){
                viewport.ScrollToVerticalOffset(y);await Task.Delay(120);Snap("desktop-scroll-"+y);
            }
            var helper=new Window{WindowStyle=WindowStyle.None,ShowInTaskbar=false,Width=68,Height=80,Left=910,Top=360,WindowStartupLocation=WindowStartupLocation.Manual};
            helper.Show();helper.Activate();await Task.Delay(320);NativeSidebar("desktop-inactive");
            helper.Close();Activate();await Task.Delay(320);NativeSidebar("desktop-active");
            
            await Resize(564,1,490);Snap("narrow");CheckHeader("narrow");SidebarCheck(564,true);
            var navItems=All(sidebar).OfType<Planner.Components.NavigationItem>().ToArray();
            for(int index=0;index<navItems.Length;index++){
                var navItem=navItems[index];navItem.Focus();await Task.Delay(90);shell.UpdateLayout();
                var ring=(Border)navItem.Template.FindName("Focus",navItem);
                var face=(Border)navItem.Template.FindName("Face",navItem);
                Log($"Rail focus {index}: button={Box(navItem)} face={Box(face)} ring={Box(ring)} opacity={ring.Opacity} radius={ring.CornerRadius.TopLeft}");
                Check(navItem.IsKeyboardFocused&&Box(ring)==Box(navItem)&&Box(face)==Box(navItem)&&ring.Opacity>.5&&ring.BorderThickness.Left>=2&&
                    Box(ring).Left>=16&&Box(ring).Right<=63&&Box(ring).Bottom<=sidebar.ActualHeight,"rail outline "+index);
                Snap("rail-focus-"+index);
            }
            await Resize(564,2.25,650);Snap("enlarged");CheckHeader("enlarged");SidebarCheck(564);
            await Resize(740);
            async Task Bars(string key,double offset){
                viewport.ScrollToVerticalOffset(offset);await Task.Delay(220);
                var pane=(Grid)viewport.Parent;
                var clips=pane.Children.OfType<Grid>().Where(g=>Panel.GetZIndex(g)<0&&g.ClipToBounds&&g.ActualHeight>0).ToArray();
                var filters=clips.Select(g=>g.Children.OfType<Grid>().Single()).ToArray();
                var tint=filters.Select(g=>(Border)g.Children[1]).ToArray();
                if(filters.Length==2){
                    var group=(GeometryGroup)filters[1].Clip;
                    var geometries=group.Children.Cast<RectangleGeometry>().ToList();
                    var timer=geometries[1];var feedback=geometries[0];
                    Log($"clip {key} {feedback.Rect} timer {timer.Rect} radius={timer.RadiusX}");
                    if(timerRow.Child!=null)Check(timer.Rect.Size==timerRow.Child.RenderSize&&timer.RadiusX==Design.CardRadius,"timer mask "+key);
                    if(notice.IsVisible&&timerRow.Child!=null)Check(feedback.Rect.Size==notice.RenderSize&&timer.Rect.Top-feedback.Rect.Bottom==10,"clear gap "+key);
                }
                Log($"{key}: {string.Join(" / ",clips.Select(c=>Box(c).ToString()))} offset {viewport.VerticalOffset} active={tint.Count(c=>c.IsVisible)}");
                Check(tint.Length>0&&tint.Select((c,i)=>c.Opacity==(i==0 ? .5 : .25)&&c.IsVisible).All(v=>v),"bar sample "+key);
                Snap(key);
                var labels=All(header).OfType<TextBlock>().Where(b=>b.IsVisible).ToList();
                foreach(var tx in labels)tx.Opacity=0;
                Snap(key+"-underlay");
                foreach(var tx in labels)tx.Opacity=1;
                foreach(var c in tint)c.Opacity=0;Snap(key+"-blur");
                foreach(var c in tint)c.Opacity=c==tint[0] ? .5 : .25;
                fixtureOpaque=true;ApplyAppearance();await Task.Delay(100);
                Check(tint.All(c=>!c.IsVisible)&&CaptureFill.Opacity==1,"opaque");Snap(key+"-opaque");
                fixtureOpaque=false;
                if(key.StartsWith("player-notice")){
                    fixtureSoftware=true;ApplyAppearance();await Task.Delay(150);
                    var raw=(VisualBrush)((Border)clips[1].Children[0]).Background;
                    Log($"Software {key}: tier {RenderCapability.Tier>>16} raw={raw.Visual!=null} controls={playerField.Opacity} {NoticeFill.Opacity}");
                    Check(raw.Visual!=null&&playerField.Opacity==1&&NoticeFill.Opacity==1&&tint.All(c=>!c.IsVisible),"software projection");
                    Snap(key+"-software");fixtureSoftware=false;
                }
                ApplyAppearance();await Task.Delay(120);
                Check(tint.All(c=>c.IsVisible)&&CaptureFill.Opacity==.6,"restore");Snap(key+"-restored");
                foreach(var tx in labels)
                    Log($"  {ContentText(tx)} {Box(tx)} {tx.Foreground}");
            }
            await Bars("scroll",75);
            await Bars("scroll-second",48);
                        Button ActionNamed(string name)=>All(capturePanel).OfType<Button>().First(b=>b.IsVisible&&Name(b)==name);
            void LogComposer(string key){
                Log($"Composer {key}, keyboard={Keyboard.FocusedElement}, title={Box(captureTitle)}, visible={capturePanel.IsVisible}");
                foreach(var control in All(capturePanel).OfType<Control>().Where(c=>c.IsVisible))
                    Log($"  {control.GetType().Name} {Name(control)} {Box(control)} enabled={control.IsEnabled}");
                Snap("composer-"+key);
            }
            var firstRows=Box(rows);var firstOffset=viewport.VerticalOffset;
            await Pointer(addTask!);await Task.Delay(240);
            LogComposer("empty");
            Check(captureTitle.IsKeyboardFocused&&Box(rows)==firstRows&&viewport.VerticalOffset==firstOffset&&!plan.IsEnabled,"add opens floating card");
            Check(captureCard.ActualWidth==504&&captureCard.ActualHeight==114,"composer size "+Box(captureCard));
            captureTitle.Text="Review the launch plan";await Task.Delay(180);
            LogComposer("typed");
            for(int i=0;i<14;i++){
                KeyStroke(0x09,shift:i>=7);await Task.Delay(90);
                Log($"Composer Tab {i} inside={capturePanel.IsKeyboardFocusWithin} active={Keyboard.FocusedElement}");
                Check(capturePanel.IsKeyboardFocusWithin,"Tab stays in composer");
            }
            captureTitle.Focus();
            var titleRect=Box(captureTitle);
            Click(ActionNamed("Estimate"));await Task.Delay(240);LogComposer("estimate");captureMinutes.Text="1441";QuickAdd(false);await Task.Delay(200);LogComposer("error");Check(captureMinutes.IsKeyboardFocused&&captureError.IsVisible,"invalid estimate");captureMinutes.Text="45";
            await Task.Delay(120);LogComposer("corrected");Check(!captureError.IsVisible&&captureTitle.Text=="Review the launch plan"&&Box(captureTitle)==titleRect,"correction");
            KeyStroke(0x1B);await Task.Delay(200);Check(capturePanel.IsVisible,"Escape collapses estimate");
            Click(ActionNamed("Details"));await Task.Delay(240);captureNotes.Text="Notes for review";captureSteps.Text="Prepare agenda\r\nCheck timeline";LogComposer("details");
            KeyStroke(0x1B);await Task.Delay(200);Check(capturePanel.IsVisible,"Escape collapses details");
            Click(ActionNamed("Today"));await Task.Delay(240);LogComposer("date");
            KeyStroke(0x1B);await Task.Delay(200);Check(capturePanel.IsVisible,"Escape collapses date");
            KeyStroke(0x1B);await Task.Delay(200);Check(!capturePanel.IsVisible&&captureTitle.Text=="Review the launch plan"&&addTask!.IsKeyboardFocused,"hide and retain");
            Click(addTask!);await Task.Delay(230);
            Check(captureTitle.Text=="Review the launch plan"&&captureTitle.IsKeyboardFocused,"restore composer");
            var submit=All(capturePanel).OfType<Button>().Single(b=>System.Windows.Automation.AutomationProperties.GetAutomationId(b)=="composerSubmit");
            await Pointer(submit);await Task.Delay(530);SetCursorPos(6,6);
            Check(!capturePanel.IsVisible&&state!["tasks"]!.AsArray().OfType<JsonNode>().Count(v=>v["title"]!.ToString()=="Review the launch plan")==1,"submit closes");
            var newTask=state!["tasks"]!.AsArray().OfType<JsonNode>().Single(v=>v["title"]!.ToString()=="Review the launch plan");
            Check(newTask["subtasks"]!.AsArray().Count==2&&(int)newTask["minutes"]! ==45&&newTask["notes"]!.ToString()=="Notes for review","saved draft fields");
            DismissNotice();
            KeyStroke(0x4e,true);await Task.Delay(250);
            Check(capturePanel.IsVisible&&captureTitle.IsKeyboardFocused,"Ctrl+N");
            captureTitle.Text="Read the briefing at 9am daily";await Task.Delay(170);
            LogComposer("schedule");
            Check(captureTime.Text=="09:00"&&captureRepeat.SelectedValue?.ToString()=="daily"&&captureCard.ActualHeight>114,"preview schedule");
            captureTitle.Clear();Escape();await Task.Delay(120);
            await Resize(564,1,490);Click(addTask!);await Task.Delay(250);LogComposer("narrow");
            await Resize(564,2.25,650);await Task.Delay(140);LogComposer("enlarged");
            captureTitle.Text="Prepare draft";Click(ActionNamed("Estimate"));await Task.Delay(140);
            captureMinutes.Text="1500";QuickAdd(false);await Task.Delay(260);LogComposer("enlarged-error");
            Check(captureError.IsVisible&&captureMinutes.IsKeyboardFocused&&Box(captureError).Bottom<=Box(captureCard).Bottom&&Box(captureMinutes).Top>=Box(captureCard).Top,"large error visible");
            captureMinutes.Text="45";await Task.Delay(230);LogComposer("enlarged-corrected");
            Check(!captureError.IsVisible&&captureMinutes.IsKeyboardFocused&&captureTitle.Text=="Prepare draft","large correction");
            Escape();await Task.Delay(160);
            Click(ActionNamed("Details"));await Task.Delay(240);LogComposer("enlarged-details");
            captureSteps.Focus();captureSteps.Text=string.Join("\r\n",Enumerable.Range(1,9).Select(i=>"Step "+i));
            captureSteps.CaretIndex=captureSteps.Text.Length;captureSteps.ScrollToEnd();captureScroll.ScrollToEnd();await Task.Delay(290);
            LogComposer("enlarged-last");Check(Box(captureSteps).Bottom<=Box(captureCard).Bottom&&captureSteps.IsKeyboardFocused,"last subtask");
            var lastOffset=captureScroll.VerticalOffset;
            captureScroll.ScrollToTop();await Task.Delay(180);
            var wheel=new MouseWheelEventArgs(Mouse.PrimaryDevice,Environment.TickCount,-120){RoutedEvent=Mouse.PreviewMouseWheelEvent};
            captureSteps.RaiseEvent(wheel);await Task.Delay(160);
            Log($"Chained wheel={wheel.Handled} offset={captureScroll.VerticalOffset} of {lastOffset} field={captureSteps.VerticalOffset}+{captureSteps.ViewportHeight} extent={captureSteps.ExtentHeight}");
            Check(wheel.Handled&&captureScroll.VerticalOffset>0&&lastOffset>0,"wheel reaches form");
            captureScroll.ScrollToEnd();await Task.Delay(100);
            KeyStroke(0x0D,true);await Task.Delay(510);
            Check(!capturePanel.IsVisible&&state!["tasks"]!.AsArray().OfType<JsonNode>().Any(t=>t["title"]!.ToString()=="Prepare draft"&&t["subtasks"]!.AsArray().Count==9),"large Ctrl+Enter submit");
            DismissNotice();await Resize(1100);

            KeyStroke(0x4B,true);await Task.Delay(245);
            Check(capturePanel.IsVisible&&captureTitle.IsKeyboardFocused,"Ctrl+K focuses capture");
            captureTitle.Text="File project notes";KeyStroke(0x0D);await Task.Delay(400);
            Check(captureTitle.Text==""&&captureTitle.IsKeyboardFocused&&capturePanel.IsVisible,"Enter repeats");
            DismissNotice();Escape();
            Click(addTask!);await Task.Delay(200);Snap("capture");
            await Bars("prompt",80);
            captureTitle.Text="Unsaved draft";Escape();Check(!capturePanel.IsVisible,"Escape hides capture");
            Click(addTask!);Check(captureTitle.Text=="Unsaved draft","draft preserved");await Task.Delay(180);
            Escape();Click(settingsItem);await Task.Delay(230);Snap("settings");
            Check(settingsBody!=null&&!capturePanel.IsVisible&&Name(settingsItem).Contains("selected"),"Settings selected");
            await Bars("settings-scroll",208);
            await Bars("settings-scroll-second",250);
            await Resize(564,1.5);Snap("settings-large");
            await Resize(564,2.25);
            foreach(var y in new[]{0,440,910,1250,1700}){
                viewport.ScrollToVerticalOffset(y);await Task.Delay(180);Snap($"settings-225-{y}");
            }
            await Resize(1100);Settings(true);await Task.Delay(270);Snap("sync");
            var url=All(settingsBody!).OfType<TextBox>().Single();
            var original=url.Text;url.Text="unsaved";
            void Dialog(bool discard){
                _=Dispatcher.InvokeAsync(async ()=>{
                    await Task.Delay(250);var win=OwnedWindows.OfType<Window>().Single(w=>w.IsVisible);
                    Snap("discard",(FrameworkElement)win.Content);if(discard)win.DialogResult=true;else win.Close();
                });
                Navigate(Page.Inbox);
            }
            Dialog(false);Check(inSettings&&url.Text=="unsaved","keep editing");
            Dialog(true);Check(!inSettings&&page==Page.Inbox,"discard");
            Navigate(Page.Today);await Task.Delay(210);ShowCapture();await Task.Delay(180);Check(captureTitle.Text=="Unsaved draft","draft on return");
            captureTitle.Clear();HideCapture();viewport.ScrollToTop();
            var item=state!["tasks"]!.AsArray().OfType<JsonNode>().Single(v=>v["title"]!.ToString().StartsWith("Review proposal"));
            Accept(Call(new{op="start",target=item["id"],version=item["version"],minutes=60,today=Today}));
            await Task.Delay(330);Snap("preparing");
            PhaseFixture(1400,paused:false);await Task.Delay(320);Snap("running");
            var still=Box(timerRow);ShowCapture();await Task.Delay(230);LogComposer("active");Check(still==Box(timerRow)&&!plan.IsEnabled,"player stable");Escape();
            await Bars("player-scroll",155);
            ShowNotice("Moved to today",undo:()=>{});await Task.Delay(280);
            await Bars("player-notice",190);await Bars("player-notice-shift",212);DismissNotice();
            viewport.ScrollToTop();await Task.Delay(200);
            async Task Motion(string key){
                Snap(key+"-compact");
                Click(expandTimer!);await Task.Delay(95);
                Log($"{key} click travel={travel?.Position}");Snap(key+"-click");
                var pos=travel?.Position;Escape();Log($"reverse displayed={pos} first={travel?.Position}");
                await Task.Delay(410);Check(overlay==null&&plan.IsVisible,"reverse");
                Snap(key+"-reversed");
                Click(expandTimer!);await Task.Delay(480);Snap(key+"-expanded");
                Check(overlay!=null&&!plan.IsVisible&&backToPlan!.IsKeyboardFocused,"expanded focus");
                Click(backToPlan!);await Task.Delay(130);Snap(key+"-collapse");Log($"{key} return travel={travel?.Position}");
                await Task.Delay(390);Snap(key+"-returned");
                Check(overlay==null&&expandTimer!.IsKeyboardFocused,"restore expand focus");
                Click(expandTimer!);
                foreach(int percent in new[]{4,12,25,38,50,60,66,69,70,75,80,85,88,90,92,94,96,98,99}){
                    travel!.Frame(percent/100d);Snap($"{key}-{percent:00}");
                }
                foreach(int percent in new[]{98,94,90,85,80,75,69,66,60,50}){
                    travel!.Frame(percent/100d);Snap($"{key}-return-{percent:00}");
                }
                FinishTravel(false);
            }
            await Motion("wide");
            await Resize(740,1,610);
            async Task Pointer(FrameworkElement el){
                var p=el.PointToScreen(new Point(el.ActualWidth/2,el.ActualHeight/2));
                SetCursorPos((int)p.X,(int)p.Y);await Task.Delay(190);
                NativeMouse(2,0,0,0,UIntPtr.Zero);await Task.Delay(40);NativeMouse(4,0,0,0,UIntPtr.Zero);
            }
            await Pointer(expandTimer!);await Task.Delay(115);Snap("native-pointer");Log($"Native pointer travel fraction={travel?.Position}");
            await Task.Delay(330);Check(overlay!=null,"native pointer opens");Snap("native-pointer-end");
            if(overlay!=null){
                var eye=All(overlay).OfType<Button>().Single(b=>Name(b)==Design.ImmersiveMode);
                eye.Focus();KeyStroke(0x0D);await Task.Delay(420);Check(immersive!=null,"eye enters immersive");
                if(immersive!=null){Snap("immersive",immersive);KeyStroke(0x1B);await Task.Delay(400);}
                Check(immersive==null&&eye.IsKeyboardFocused,"Escape eye restoration");Snap("eye-focused");
                await Pointer(backToPlan!);await Task.Delay(180);Snap("native-pointer-collapse");await Task.Delay(300);
                Check(overlay==null,"native pointer restores");
                if(overlay!=null)FinishTravel(false);
            }
            Click(expandTimer!);await Task.Delay(440);
            async Task DragTo(int distance){
                var p=stage.PointToScreen(new Point(370,200+distance));
                SetCursorPos((int)p.X,(int)p.Y);await Task.Delay(85);
            }
            await DragTo(0);NativeMouse(2,0,0,0,UIntPtr.Zero);await Task.Delay(80);
            await DragTo(180);Snap("drag-down");var down=travel?.Position;
            await DragTo(77);Snap("drag-reverse");var reverse=travel?.Position;
            NativeMouse(4,0,0,0,UIntPtr.Zero);await Task.Delay(390);
            Log($"Drag fractions {down} -> {reverse}");
            Check(down is >.67 and <.73&&reverse is >.84 and <.91&&travel==null&&overlay!=null,"interactive reversal");
            if(overlay!=null)FinishTravel(false);
            SetCursorPos(6,6);
            var initialRect=Box(compactParts!.Primary);
            foreach(var dest in new[]{Page.Progress,Page.Inbox,Page.Upcoming,Page.Today}){
                KeyStroke((byte)(0x31+(int)dest),true);await Task.Delay(220);
                Check(page==dest&&!inSettings&&Box(compactParts!.Primary)==initialRect,"Pause anchored Ctrl+"+((int)dest+1));
                Log($"Ctrl+{(int)dest+1} {page} pause={Box(compactParts!.Primary)}");
                CheckHeader(dest.ToString(),true);
                Snap("live-"+dest);
            }
            KeyStroke(0xBC,true);await Task.Delay(200);Check(inSettings&&Box(compactParts!.Primary)==initialRect,"Pause anchored Settings");
            Log($"Ctrl+, Settings={inSettings} pause={Box(compactParts!.Primary)}");CheckHeader("Settings",true);Escape();
            await Resize(740);
            PhaseFixture(3600);await Task.Delay(75);Snap("pause-phase");await Task.Delay(270);await Motion("paused");
            ShowCapture();captureTitle.Text="Draft across resizes";
            foreach(int w in new[]{564,583,584,631,632,699,700,746,747,899,900,1099,1100}){
                await Resize(w);
                updateSidebar?.Invoke(1337);
                shell.UpdateLayout();SidebarCheck(w,w==699||w==700);
                Check(captureTitle.IsKeyboardFocused&&captureTitle.Text=="Draft across resizes","draft "+w);
                var layout=Planner.Components.WorkspaceLayout.At(w);
                var area=compactParts!.Surface.ActualWidth;
                var button=compactParts.Primary;
                var pad=button.Padding.Left;
                var mode=Planner.Components.WorkspaceLayout.PlayerAt(area,200);
                Log($"Responsive w={w} rail={sidebar.ActualWidth} usable={area} mode={mode} pause={Box(button)} padding={pad}");
                Check(area==w-layout.Sidebar-2*layout.Gutter&&pad==0,"breakpoints "+w);
                Check(button.ActualWidth==50&&button.ActualHeight==50&&compactParts.Finish.ActualWidth==50&&
                    !All(button).OfType<TextBlock>().Any()&&!All(compactParts.Finish).OfType<TextBlock>().Any()&&
                    Name(button)==Design.ResumeTimer&&Name(compactParts.Finish)==Design.FinishTask&&
                    Box(expandTimer!).Right<=Box(button).Left,"compact icon-only controls "+w);
                Check(button.ActualHeight>=44&&Box(compactParts.Finish).Right<=Box(compactParts.Surface).Right,"player bounds "+w);
                Snap("responsive-"+w);
            }
            await Resize(740,2.25);updateSidebar?.Invoke(1337);shell.UpdateLayout();Snap("sidebar-225");SidebarCheck(740);
            updateSidebar?.Invoke(2);captureTitle.Clear();HideCapture();
            await Resize(564);Click(settingsItem);await Task.Delay(240);SidebarCheck(564,true);Snap("rail-settings");Escape();
            await Resize(564,1.5,620);await Motion("stacked");
            await Resize(564,2.25,650);await Motion("enlarged");
            PhaseFixture(3600,notes:true,longNote:true);await Task.Delay(200);
            Click(expandTimer!);travel!.Frame(.65);Snap("long-note-65");FinishTravel(true);
            await Task.Delay(250);Snap("long-note-full");
            ((ScrollViewer)expandedParts!.Summary!.Parent).ScrollToBottom();await Task.Delay(200);Snap("long-note-end");
            Click(backToPlan!);travel!.Frame(.85);Snap("long-note-85");FinishTravel(false);
            PhaseFixture(3600);
            await Resize(740);Click(settingsItem);await Task.Delay(250);Snap("settings-player");
            await Bars("settings-player-scroll",204);
            Settings(true);await Task.Delay(220);var token=All(settingsBody!).OfType<PasswordBox>().Single();token.Password="test-only";
            await Motion("preferences");
            Check(token.Password=="test-only"&&settingsBody!=null,"sync draft through timer");
            token.Clear();Escape();await Task.Delay(230);
            PhaseFixture(3600,notes:true);await Task.Delay(300);await Motion("note");
            ToggleTime();await Task.Delay(250);await Motion("hidden");
            Check(clock.Text==""&&compactParts?.Strip==null,"hidden time");ToggleTime();
            fixtureMotion=false;Click(expandTimer!);Check(travel==null&&overlay!=null,"motion off open");
            await Task.Delay(160);Snap("motion-off");Escape();Check(overlay==null&&plan.IsVisible,"motion off closed");
            fixtureMotion=true;Click(expandTimer!);await Task.Delay(100);ToggleTime();await Task.Delay(110);Snap("privacy");
            Check(largeClock?.Text==""&&expandedParts?.Strip==null,"immediate privacy");
            await Task.Delay(280);Escape();await Task.Delay(390);ToggleTime();
            PhaseFixture(1200,paused:false,rest:true);await Task.Delay(80);Snap("rest-phase");await Task.Delay(240);
            Click(expandTimer!);await Task.Delay(160);Snap("break-travel");await Task.Delay(365);Snap("break-expanded");
            Escape();await Task.Delay(410);PhaseFixture(1200,paused:false,count:true);await Task.Delay(340);
            Check(compactParts?.Strip==null,"count up omits strip");
            Click(expandTimer!);await Task.Delay(145);Snap("count-travel");
            var replacement=state!.DeepClone();replacement["serial"]=(long)state["serial"]!+1;
            replacement["session"]!["id"]="hosted-replacement";replacement["session"]!["title"]="Second timer";
            Accept(replacement);await Task.Delay(420);Snap("replacement");
            Check(overlay==null&&travel==null&&plan.IsVisible&&Name(expandTimer!).Contains("Second timer"),"replacement cancelled transition");
            Navigate(Page.Upcoming);await Task.Delay(230);Snap("upcoming");
            Navigate(Page.Progress);await Task.Delay(230);Snap("progress");Navigate(Page.Inbox);await Task.Delay(230);Snap("inbox");
            Log($"COMPLETED failures={failures}");
            if(failures!=0)Environment.Exit(3);
