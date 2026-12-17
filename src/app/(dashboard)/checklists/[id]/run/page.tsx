"use client";

import { useState, useEffect, useRef, use } from "react";
import { useRouter } from "next/navigation";
import { useAuth } from "@/contexts/auth-context";
import { useToast } from "@/contexts/toast-context";
import { CameraCapture } from "@/components/ui/camera-capture";
import { Alert, Button, Textarea } from "@/components/ui";
import { hasAnswer, hasValidFailureComment, isFailed } from "@/lib/checklist/failure";
import { canCompleteWithSaves, OrderedAnswerSaves, type OrderedAnswer, type AnswerPatch, type AnswerTransport } from "@/lib/checklist/ordered-saves";
import { DraftAutosave } from "@/lib/checklist/draft-autosave";
import { installSaveNavigationGuard } from "@/lib/checklist/save-navigation";
import { PhotoSession } from "@/lib/checklist/photo-session";
import { isTypingElement, shouldAutoAdvance } from "@/lib/checklist/section-advance";

interface ChecklistRun {
  id: string;
  template_id: string;
  machine_id: string;
  user_id: string;
  status: string;
  started_at: string;
  job_number: string | null;
  part_number: string | null;
  program_name: string | null;
}

interface ChecklistItem {
  id: string;
  label?: string;
  question?: string; // Legacy format
  type: "yes_no" | "numeric" | "text";
  critical?: boolean;
  required?: boolean;
  photoRequired?: boolean; // Requires photo upload
  hint?: string;
  guidance?: string; // Legacy format
  minValue?: number;
  maxValue?: number;
  min_value?: number; // Legacy format
  max_value?: number; // Legacy format
  unit?: string;
  referenceImageUrl?: string; // Reference image
  reference_image_url?: string; // Legacy format
}

interface ChecklistSection {
  id: string;
  title: string;
  description?: string;
  items: ChecklistItem[];
}

interface ChecklistTemplate {
  id: string;
  name: string;
  type: string;
  json_definition: {
    sections: ChecklistSection[];
  };
}

interface Machine {
  id: string;
  name: string;
}

type ChecklistAnswer = OrderedAnswer;

const answerTransport: AnswerTransport = {
  async write(answer, sectionId, writeId) {
    const response = await fetch("/api/checklist-answers", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      credentials: "include",
      signal: AbortSignal.timeout(12000),
      body: JSON.stringify({
        runId: answer.run_id, sectionId, itemId: answer.item_id, value: answer.value,
        comment: answer.comment, photoUrl: answer.photo_url,
        expectedRevision: answer.stage2_revision, writeId,
      }),
    });
    if (!response.ok) throw new Error(`Save failed (${response.status}). Retry before leaving.`);
    const data = await response.json();
    if (!data.answer) throw new Error("Server did not confirm the saved answer.");
    return data.answer;
  },
  async read(runId, itemId) {
    const params = new URLSearchParams({ runId, itemId });
    const response = await fetch(`/api/checklist-answers?${params}`, {
      credentials: "include", cache: "no-store", signal: AbortSignal.timeout(12000),
    });
    if (!response.ok) throw new Error(`Unable to check saved answer (${response.status}).`);
    const data = await response.json();
    if (data.answer && !data.answer.stage2_revision) throw new Error("Ordered answer migration is not installed.");
    return data.answer;
  },
};

const cardStyle: React.CSSProperties = {
  background: 'white',
  borderRadius: '12px',
  boxShadow: '0 1px 3px rgba(0,0,0,0.1)',
  border: '1px solid #e2e8f0',
};

const BRAND_BLUE = '#0057A8';
const failureCommentsEnabled = process.env.NEXT_PUBLIC_OPERATOR_FAILURE_COMMENTS_ENABLED === "true";
// Off by default. When "true", finishing a section by tapping an answer moves on to the next one.
const sectionAutoAdvanceEnabled = process.env.NEXT_PUBLIC_SECTION_AUTO_ADVANCE_ENABLED === "true";

export default function ChecklistRunPage({ params }: { params: Promise<{ id: string }> }) {
  const resolvedParams = use(params);
  const router = useRouter();
  const { user } = useAuth();
  const { showToast } = useToast();

  const [run, setRun] = useState<ChecklistRun | null>(null);
  const [template, setTemplate] = useState<ChecklistTemplate | null>(null);
  const [machine, setMachine] = useState<Machine | null>(null);
  const [answers, setAnswers] = useState<Map<string, ChecklistAnswer>>(new Map());
  const answersRef = useRef<Map<string, ChecklistAnswer>>(new Map());
  const saves = useRef<OrderedAnswerSaves | null>(null);
  const [saveStates, setSaveStates] = useState<Map<string, "saving" | "saved" | "error">>(new Map());
  const [saveErrors, setSaveErrors] = useState<Map<string, string>>(new Map());
  const [pendingInputs, setPendingInputs] = useState<Set<string>>(new Set());
  const pendingInputsRef = useRef(new Set<string>());
  const invalidInputsRef = useRef(new Set<string>());
  // Local, uncontrolled-style drafts for text/numeric inputs so typing is not
  // interrupted by the async save + re-render cycle. Committed to the DB onBlur.
  const [inputDrafts, setInputDrafts] = useState<Map<string, string>>(new Map());
  const [currentSectionIndex, setCurrentSectionIndex] = useState(0);
  const [commentingItemId, setCommentingItemId] = useState<string | null>(null);
  const [uploadingItemId, setUploadingItemId] = useState<string | null>(null);
  const photoSession = useRef(new PhotoSession());
  const [photoSessionId, setPhotoSessionId] = useState(0);
  const [commentText, setCommentText] = useState("");
  const [isLoading, setIsLoading] = useState(true);
  const [isCompleting, setIsCompleting] = useState(false);
  const [isCompleted, setIsCompleted] = useState(false);
  const completionHeading = useRef<HTMLHeadingElement>(null);
  const completionLock = useRef(false);
  const isSaving = pendingInputs.size > 0 || Array.from(saveStates.values()).includes("saving");
  const hasSaveErrors = Array.from(saveStates.values()).includes("error");
  
  // Concern modal state
  const [concernItemId, setConcernItemId] = useState<string | null>(null);
  const [concernItemLabel, setConcernItemLabel] = useState<string>("");
  const [concernDescription, setConcernDescription] = useState("");
  const [concernSeverity, setConcernSeverity] = useState<"low" | "medium" | "high" | "critical">("medium");
  const [concernPhotoUrl, setConcernPhotoUrl] = useState<string | null>(null);
  const [isSubmittingConcern, setIsSubmittingConcern] = useState(false);
  const [showConcernCamera, setShowConcernCamera] = useState(false);
  const loadGeneration = useRef(0);

  useEffect(() => {
    if (isCompleted) completionHeading.current?.focus();
  }, [isCompleted]);

  useEffect(() => {
    const session = photoSession.current;
    return () => session.cancel();
  }, [resolvedParams.id]);

  useEffect(() => {
    const generations = loadGeneration;
    const generation = ++generations.current;
    const controller = new AbortController();
    void fetchData(generation, controller);
    return () => { generations.current++; controller.abort(); saves.current?.dispose(); };
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [resolvedParams.id]);

  const fetchData = async (generation: number, controller: AbortController) => {
    setIsLoading(true);
    const timeoutId = setTimeout(() => controller.abort(), 12000);

    try {
      const res = await fetch(`/api/checklist-run?runId=${encodeURIComponent(resolvedParams.id)}`, {
        credentials: "include",
        signal: controller.signal,
      });
      if (loadGeneration.current !== generation) return;

      if (!res.ok) {
        router.push(`/checklists/${resolvedParams.id}`);
        return;
      }

      const { run: runData, template: templateData, machine: machineData, answers: answersData } =
        await res.json();
      if (loadGeneration.current !== generation) return;

      if (!runData || runData.status !== "in_progress") {
        router.push(`/checklists/${resolvedParams.id}`);
        return;
      }

      setRun(runData);
      setTemplate(templateData);
      setMachine(machineData);

      const loadedAnswers: ChecklistAnswer[] = (answersData || []).map((answer: ChecklistAnswer) => ({
        ...answer, comment: answer.comment ?? null, photo_url: answer.photo_url ?? null,
      }));
      const answersMap = new Map<string, ChecklistAnswer>();
      loadedAnswers.forEach((a) => {
        answersMap.set(a.item_id, a);
      });
      saves.current = new OrderedAnswerSaves(runData.id, loadedAnswers, answerTransport, (itemId, answer, status, error) => {
        if (loadGeneration.current !== generation) return;
        answersRef.current = new Map(answersRef.current).set(itemId, answer);
        setAnswers(answersRef.current);
        const effectiveStatus = invalidInputsRef.current.has(itemId) ? "error" :
          pendingInputsRef.current.has(itemId) && status === "saved" ? "saving" : status;
        setSaveStates((states) => new Map(states).set(itemId, effectiveStatus));
        setSaveErrors((errors) => {
          const next = new Map(errors);
          if (error) next.set(itemId, error);
          else next.delete(itemId);
          return next;
        });
      });
      answersRef.current = answersMap;
      setAnswers(answersMap);
    } catch (err) {
      if (loadGeneration.current !== generation) return;
      console.error("[ChecklistRun] Error loading run:", err);
      showToast({
        type: "error", title: "Couldn't load checklist",
        description: err instanceof Error ? err.message : "Please try again.",
      });
      router.push(`/checklists/${resolvedParams.id}`);
      return;
    } finally {
      clearTimeout(timeoutId);
      if (loadGeneration.current === generation) setIsLoading(false);
    }
  };

  const saveAnswer = (sectionId: string, itemId: string, patch: AnswerPatch, debounceMs = 0) => {
    if (!run || completionLock.current || !saves.current) return;
    saves.current.change(sectionId, itemId, patch, debounceMs);
  };

  const handleAnswer = (sectionId: string, itemId: string, value: boolean) => {
    saveAnswer(sectionId, itemId, { value });
    if (!value && failureCommentsEnabled) focusFailureComment(itemId);
  };

  const focusFailureComment = (itemId: string) => {
    if (!failureCommentsEnabled) return;
    requestAnimationFrame(() => {
      const field = document.getElementById(`failure-comment-${itemId}`);
      field?.scrollIntoView({ block: "nearest" });
      field?.focus();
    });
  };

  // The value shown in a text/numeric field: the local draft if the user has
  // started typing, otherwise the last saved answer value.
  const getInputValue = (itemId: string): string => {
    if (inputDrafts.has(itemId)) return inputDrafts.get(itemId) ?? "";
    const answer = answers.get(itemId);
    return answer?.value !== undefined && answer?.value !== null ? String(answer.value) : "";
  };

  // Debounce timers per item so we can auto-save text/numeric answers a short
  // moment after the user stops typing. Relying only on onBlur is fragile
  // (especially on tablets, where blur can fail to fire when tapping between
  // elements or dismissing the on-screen keyboard), which is why typed answers
  // could appear not to save.
  const autosave = useRef(new DraftAutosave());
  useEffect(() => {
    const drafts = autosave.current;
    return () => drafts.dispose();
  }, []);

  const handleInputChangeWithAutosave = (
    sectionId: string,
    itemId: string,
    type: "text" | "numeric",
    value: string
  ) => {
    if (completionLock.current) return;
    setInputDrafts((prev) => new Map(prev).set(itemId, value));
    pendingInputsRef.current.add(itemId);
    setPendingInputs((previous) => new Set(previous).add(itemId));
    setSaveStates((previousStates) => new Map(previousStates).set(itemId, "saving"));

    autosave.current.edit(itemId, value, (raw) => persistInputDraft(sectionId, itemId, type, raw));
  };

  // Persist a text/numeric draft to the database (called onBlur / Enter).
  // The raw value is read straight from the input element at commit time and
  // passed in. Relying on the `inputDrafts` state here was unreliable: the
  // blur handler could close over a stale copy of the map, so the value the
  // user typed was silently dropped and never saved.
  const commitInputDraft = (sectionId: string, itemId: string, type: "text" | "numeric", explicitValue?: string) => {
    const raw = explicitValue !== undefined ? explicitValue : inputDrafts.get(itemId);
    if (raw === undefined) return;
    autosave.current.flush(itemId, raw, (value) => persistInputDraft(sectionId, itemId, type, value));
  };

  const persistInputDraft = (sectionId: string, itemId: string, type: "text" | "numeric", raw: string): boolean => {
    pendingInputsRef.current.delete(itemId);
    setPendingInputs((previous) => {
      const next = new Set(previous);
      next.delete(itemId);
      return next;
    });

    if (type === "numeric") {
      if (raw === "") {
        invalidInputsRef.current.delete(itemId);
        saveAnswer(sectionId, itemId, { value: null });
        return true;
      }
      const num = Number(raw);
      if (!Number.isFinite(num)) {
        invalidInputsRef.current.add(itemId);
        setSaveStates((previousStates) => new Map(previousStates).set(itemId, "error"));
        return false;
      }
      invalidInputsRef.current.delete(itemId);
      saveAnswer(sectionId, itemId, { value: num });
      const item = template?.json_definition.sections
        .flatMap((section) => section.items).find((candidate) => candidate.id === itemId);
      if (item && isFailed(item, num)) focusFailureComment(itemId);
    } else {
      saveAnswer(sectionId, itemId, { value: raw || null });
    }
    return true;
  };

  const [commentingSectionId, setCommentingSectionId] = useState<string | null>(null);
  const [uploadingSectionId, setUploadingSectionId] = useState<string | null>(null);

  const navigationBlocked = useRef(false);
  const navigationMarker = useRef<string | null>(null);
  useEffect(() => {
    navigationBlocked.current = isSaving || hasSaveErrors || !!uploadingItemId || !!commentingItemId || isCompleting;
  }, [isSaving, hasSaveErrors, uploadingItemId, commentingItemId, isCompleting]);

  useEffect(() => {
    const isBlocked = () => navigationBlocked.current || pendingInputsRef.current.size > 0 ||
      invalidInputsRef.current.size > 0 || !!saves.current?.isBlocked() || completionLock.current;
    const marker = navigationMarker.current ?? crypto.randomUUID();
    navigationMarker.current = marker;
    return installSaveNavigationGuard(window, document, marker, isBlocked, () => {
      showToast({ type: "error", title: "Finish saving before leaving", description: "Wait for saves or retry failed answers." });
    });
  }, [showToast]);

  const handleAddComment = (sectionId: string, itemId: string) => {
    setCommentingSectionId(sectionId);
    setCommentingItemId(itemId);
    setCommentText(answers.get(itemId)?.comment || "");
  };

  const handleAddPhoto = (sectionId: string, itemId: string) => {
    setPhotoSessionId(photoSession.current.begin());
    setUploadingSectionId(sectionId);
    setUploadingItemId(itemId);
  };

  const handlePhotoUpload = (itemId: string, photoUrl: string) => {
    if (!uploadingSectionId) return;
    saveAnswer(uploadingSectionId, itemId, { photo_url: photoUrl || null });
  };

  const handleSaveComment = () => {
    if (!commentingItemId || !commentingSectionId) return;
    saveAnswer(commentingSectionId, commentingItemId, { comment: commentText });
    setCommentingSectionId(null);
    setCommentingItemId(null);
    setCommentText("");
  };

  // Raise Concern handlers
  const handleRaiseConcern = (itemId: string, itemLabel: string) => {
    setConcernItemId(itemId);
    setConcernItemLabel(itemLabel);
    setConcernDescription("");
    setConcernSeverity("medium");
    setConcernPhotoUrl(null);
    setShowConcernCamera(false);
  };

  const handleSubmitConcern = async () => {
    if (!concernItemId || !concernDescription.trim() || !run || !machine) return;
    setIsSubmittingConcern(true);

    try {
      const controller = new AbortController();
      const timeoutId = setTimeout(() => controller.abort(), 12000);
      const res = await fetch("/api/machine-concerns", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        credentials: "include",
        signal: controller.signal,
        body: JSON.stringify({
          machineId: machine.id,
          checklistRunId: run.id,
          checklistItemId: concernItemId,
          checklistItemName: concernItemLabel,
          severity: concernSeverity,
          description: concernDescription,
          photoUrl: concernPhotoUrl,
        }),
      });
      clearTimeout(timeoutId);

      if (!res.ok) {
        let description = "Couldn't raise the concern. Please try again.";
        try {
          const errJson = await res.json();
          if (errJson?.code === "42P01") {
            description = "Concern feature not yet enabled (missing database table).";
          } else if (errJson?.error) {
            description = errJson.error;
          }
        } catch {
          // keep default message
        }
        console.error("Error submitting concern:", res.status, description);
        showToast({ type: "error", title: "Couldn't raise concern", description });
        setIsSubmittingConcern(false);
        return;
      }

      // Close modal
      setConcernItemId(null);
      setConcernItemLabel("");
      setConcernDescription("");
      setConcernPhotoUrl(null);
    } catch (err) {
      console.error("Error submitting concern:", err);
      showToast({
        type: "error",
        title: "Couldn't raise concern",
        description: "Something went wrong. Please try again.",
      });
    }

    setIsSubmittingConcern(false);
  };

  const handleConcernPhotoCapture = (photoUrl: string) => {
    setConcernPhotoUrl(photoUrl);
    setShowConcernCamera(false);
  };

  const updateRunStatus = async (status: "completed" | "aborted") => {
    const controller = new AbortController();
    const timeoutId = setTimeout(() => controller.abort(), 12000);
    const res = await fetch("/api/checklist-runs", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      credentials: "include",
      signal: controller.signal,
      body: JSON.stringify({ runId: run!.id, status }),
    });
    clearTimeout(timeoutId);
    if (!res.ok) {
      let description = "Please try again or contact your administrator.";
      try {
        const errJson = await res.json();
        if (errJson?.error) description = errJson.error;
      } catch {
        // keep default message
      }
      throw new Error(description);
    }
  };

  const handleComplete = async () => {
    if (!run || !canCompleteWithSaves(allItemsAnswered, completionLock.current,
      pendingInputsRef.current.size, invalidInputsRef.current.size, saves.current)) return;
    completionLock.current = true;
    setIsCompleting(true);

    try {
      await updateRunStatus("completed");
      setIsCompleted(true);
      setIsCompleting(false);
    } catch (err) {
      console.error("Error completing checklist:", err);
      showToast({
        type: "error",
        title: "Couldn't submit checklist",
        description: err instanceof Error ? err.message : "Please try again.",
      });
      completionLock.current = false;
      setIsCompleting(false);
    }
  };

  const handleAbort = async () => {
    if (!run || navigationBlocked.current || pendingInputsRef.current.size > 0 ||
        invalidInputsRef.current.size > 0 || saves.current?.isBlocked() || completionLock.current) {
      showToast({ type: "error", title: "Finish saving before aborting" });
      return;
    }
    if (!confirm("Are you sure you want to abort this checklist? This cannot be undone.")) return;
    completionLock.current = true;
    setIsCompleting(true);

    try {
      await updateRunStatus("aborted");
      router.push(`/checklists/${run.id}`);
    } catch (err) {
      console.error("Error aborting checklist:", err);
      showToast({
        type: "error",
        title: "Couldn't abort checklist",
        description: err instanceof Error ? err.message : "Please try again.",
      });
      completionLock.current = false;
      setIsCompleting(false);
    }
  };

  // --- Moving between sections (phone friendly) -------------------------------
  const sectionHeadingRef = useRef<HTMLHeadingElement | null>(null);
  const [sectionJumpCount, setSectionJumpCount] = useState(0);
  const seenIncompleteSections = useRef(new Set<string>());

  const goToSection = (index: number) => {
    setCurrentSectionIndex(index);
    setSectionJumpCount((count) => count + 1);
  };

  // Once the new section has rendered, bring its first question into view.
  useEffect(() => {
    if (sectionJumpCount === 0) return;
    const frame = requestAnimationFrame(() => {
      const heading = sectionHeadingRef.current;
      if (!heading) return;
      const reduceMotion = window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
      heading.scrollIntoView({ block: "start", behavior: reduceMotion ? "auto" : "smooth" });
      heading.focus({ preventScroll: true });
    });
    return () => cancelAnimationFrame(frame);
  }, [sectionJumpCount]);

  // Optional: move on by itself when the operator finishes a section by tapping an answer.
  useEffect(() => {
    if (!sectionAutoAdvanceEnabled) return;
    const sections = template?.json_definition?.sections ?? [];
    const section = sections[currentSectionIndex];
    if (!section) return;
    const isComplete = (read: (id: string) => Parameters<typeof hasAnswer>[0]) =>
      section.items.length > 0 && section.items.every((item) => hasAnswer(read(item.id)));
    if (!isComplete((id) => answers.get(id)?.value)) {
      seenIncompleteSections.current.add(section.id);
      return;
    }
    if (!seenIncompleteSections.current.has(section.id)) return;
    const timer = setTimeout(() => {
      const latest = answersRef.current;
      const advance = shouldAutoAdvance({
        isLastSection: currentSectionIndex >= sections.length - 1,
        sectionComplete: isComplete((id) => latest.get(id)?.value),
        seenIncomplete: true,
        sectionHasFailedItem: section.items.some((item) => isFailed(item, latest.get(item.id)?.value)),
        missingPhotos: section.items.filter((item) => item.photoRequired && !latest.get(item.id)?.photo_url).length,
        hasPendingInput: pendingInputsRef.current.size > 0 || invalidInputsRef.current.size > 0,
        isTyping: isTypingElement(document.activeElement as HTMLElement | null),
        isSaving,
        hasSaveErrors,
        isCompleting: isCompleting || completionLock.current,
      });
      if (!advance) return;
      seenIncompleteSections.current.delete(section.id);
      setCurrentSectionIndex(currentSectionIndex + 1);
      setSectionJumpCount((count) => count + 1);
    }, 700);
    return () => clearTimeout(timer);
  }, [answers, template, currentSectionIndex, isSaving, hasSaveErrors, isCompleting]);

  if (isLoading || !run || !template) {
    return (
      <div style={{ maxWidth: '800px', margin: '0 auto' }}>
        <div style={{ height: '32px', background: '#f3f4f6', borderRadius: '8px', width: '200px', marginBottom: '24px' }} />
        <div style={{ ...cardStyle, height: '400px' }} />
      </div>
    );
  }

  if (isCompleted) {
    return (
      <section style={{ ...cardStyle, maxWidth: '600px', margin: '0 auto', padding: '24px' }}>
        <h1 ref={completionHeading} tabIndex={-1} style={{ fontSize: '24px', margin: '0 0 12px' }}>
          Checklist completed
        </h1>
        <p>{template.name}{machine ? ` — ${machine.name}` : ''}</p>
        <p>Inspection reference: <strong style={{ overflowWrap: 'anywhere' }}>{run.id}</strong></p>
        {run.job_number && <p>Job number: <strong>{run.job_number}</strong></p>}
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: '12px', marginTop: '24px' }}>
          <Button type="button" onClick={() => router.push(`/checklists/${run.id}`)}>
            View completed checklist
          </Button>
          <Button type="button" variant="secondary" onClick={() => router.push('/checklists')}>
            Back to checklists
          </Button>
        </div>
      </section>
    );
  }

  const sections = template.json_definition?.sections || [];
  const currentSection = sections[currentSectionIndex];
  const totalItems = sections.reduce((acc, s) => acc + s.items.length, 0);
  const answeredCount = sections.reduce((count, section) =>
    count + section.items.filter((item) => hasAnswer(answers.get(item.id)?.value)).length, 0);
  
  // Count failed items - yes_no = false, numeric = out of range
  const failedCount = sections.reduce((acc, section) => {
    return acc + section.items.filter(item => {
      return isFailed(item, answers.get(item.id)?.value);
    }).length;
  }, 0);
  const missingFailureComments = !failureCommentsEnabled ? 0 : sections.reduce((count, section) =>
    count + section.items.filter((item) => {
      const answer = answers.get(item.id);
      return isFailed(item, answer?.value) && !hasValidFailureComment(answer?.comment);
    }).length, 0);
  
  // Count items with missing required photos
  const missingPhotos = sections.reduce((acc, section) => {
    return acc + section.items.filter(item => {
      if (!item.photoRequired) return false;
      const answer = answers.get(item.id);
      return !answer || !answer.photo_url;
    }).length;
  }, 0);
  
  const progress = totalItems > 0 ? (answeredCount / totalItems) * 100 : 0;

  const allItemsAnswered = answeredCount >= totalItems && missingPhotos === 0 &&
    missingFailureComments === 0 && !isSaving && !hasSaveErrors && !uploadingItemId;

  return (
    <fieldset className="checklist-run-shell" disabled={isCompleting}>
      {/* Header */}
      <div className="checklist-run-header" style={{ ...cardStyle, padding: '20px', marginBottom: '16px' }}>
        <div className="checklist-run-heading" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', marginBottom: '16px' }}>
          <div>
            <h1 style={{ fontSize: '20px', fontWeight: 'bold', color: '#111827', margin: 0 }}>{template.name}</h1>
            <p style={{ color: '#6b7280', margin: '4px 0 0 0' }}>{machine?.name}</p>
          </div>
          <div style={{ textAlign: 'right' }}>
            <p style={{ fontSize: '12px', color: '#6b7280', margin: 0 }}>Inspection ID</p>
            <p style={{ fontSize: '14px', fontWeight: '600', color: '#111827', margin: '2px 0 0 0', fontFamily: 'monospace' }}>
              {run.id.slice(0, 8).toUpperCase()}
            </p>
          </div>
        </div>

        <div className="checklist-run-operator-meta" style={{ display: 'flex', alignItems: 'center', gap: '16px', marginBottom: '12px' }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
            <div style={{ width: '32px', height: '32px', background: BRAND_BLUE, borderRadius: '50%', display: 'flex', alignItems: 'center', justifyContent: 'center', color: 'white', fontWeight: '600', fontSize: '12px' }}>
              {user?.name?.charAt(0).toUpperCase() || 'U'}
            </div>
            <div>
              <p style={{ fontSize: '12px', color: '#6b7280', margin: 0 }}>Operator</p>
              <p style={{ fontSize: '14px', fontWeight: '500', color: '#111827', margin: 0 }}>{user?.name}</p>
            </div>
          </div>
          {run.job_number && (
            <div>
              <p style={{ fontSize: '12px', color: '#6b7280', margin: 0 }}>Job</p>
              <p style={{ fontSize: '14px', fontWeight: '500', color: '#111827', margin: 0 }}>{run.job_number}</p>
            </div>
          )}
          {run.part_number && (
            <div>
              <p style={{ fontSize: '12px', color: '#6b7280', margin: 0 }}>Part</p>
              <p style={{ fontSize: '14px', fontWeight: '500', color: '#111827', margin: 0 }}>{run.part_number}</p>
            </div>
          )}
        </div>

        {/* Progress Bar */}
        <div>
          <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: '4px' }}>
            <span style={{ fontSize: '12px', fontWeight: '500', color: '#6b7280' }}>Progress</span>
            <span style={{ fontSize: '12px', fontWeight: '500', color: '#6b7280' }}>{answeredCount} / {totalItems}</span>
          </div>
          <div role="progressbar" aria-label="Checklist answers completed" aria-valuemin={0}
            aria-valuemax={totalItems || 1} aria-valuenow={answeredCount}
            aria-valuetext={`${answeredCount} of ${totalItems} answers completed`}
            style={{ height: '8px', background: '#e2e8f0', borderRadius: '4px', overflow: 'hidden' }}>
            <div style={{ height: '100%', background: BRAND_BLUE, width: `${progress}%`, transition: 'width 0.3s' }} />
          </div>
          {failedCount > 0 && (
            <p style={{ fontSize: '12px', color: '#dc2626', margin: '8px 0 0 0' }}>
              ⚠️ {failedCount} item{failedCount > 1 ? 's' : ''} failed
            </p>
          )}
          {missingFailureComments > 0 && (
            <p role="status" style={{ color: 'var(--danger-700)', marginTop: '8px' }}>
              {missingFailureComments} failure{missingFailureComments === 1 ? "" : "s"} need a comment
            </p>
          )}
          {missingPhotos > 0 && (
            <p style={{ fontSize: '12px', color: '#dc2626', margin: '8px 0 0 0' }}>
              📷 {missingPhotos} required photo{missingPhotos > 1 ? 's' : ''} missing
            </p>
          )}
        </div>
      </div>

      <div className="checklist-run-workspace">
      {/* Section Navigation */}
      <nav className="checklist-run-section-navigation" aria-label="Checklist sections" style={{ display: 'flex', gap: '8px', marginBottom: '16px', overflowX: 'auto', paddingBottom: '4px' }}>
        {sections.map((section, idx) => {
          const sectionAnswers = section.items.filter(item => hasAnswer(answers.get(item.id)?.value)).length;
          const isComplete = sectionAnswers === section.items.length;
          const hasFailed = section.items.some(item => isFailed(item, answers.get(item.id)?.value));
          const sectionMissingPhotos = section.items.filter((item) =>
            item.photoRequired && !answers.get(item.id)?.photo_url).length;

          return (
            <button
              key={section.id}
              type="button"
              aria-current={currentSectionIndex === idx ? "step" : undefined}
              className="checklist-run-section-link"
              onClick={() => goToSection(idx)}
              style={{
                padding: '8px 16px',
                borderRadius: '8px',
                border: currentSectionIndex === idx ? `2px solid ${BRAND_BLUE}` : '1px solid #e2e8f0',
                background: currentSectionIndex === idx ? '#eff6ff' : 'white',
                color: currentSectionIndex === idx ? BRAND_BLUE : '#374151',
                fontWeight: currentSectionIndex === idx ? '600' : '400',
                fontSize: '14px',
                cursor: 'pointer',
                whiteSpace: 'nowrap',
                display: 'flex',
                alignItems: 'center',
                gap: '6px',
              }}
            >
              <span className="checklist-run-section-name">{section.title}</span>
              <span className="checklist-run-section-status">
                {sectionMissingPhotos > 0
                  ? `${sectionMissingPhotos} photo${sectionMissingPhotos === 1 ? "" : "s"}`
                  : hasFailed
                    ? "Review"
                    : isComplete
                      ? "Done"
                      : `${sectionAnswers}/${section.items.length}`}
              </span>
            </button>
          );
        })}
      </nav>
      <section className="checklist-run-main" aria-label="Checklist progress and active section">

      {/* Current Section */}
      {currentSection && (
        <div className="checklist-run-section-card" style={{ ...cardStyle, marginBottom: '16px' }}>
          <div style={{ padding: '20px', borderBottom: '1px solid #e2e8f0' }}>
            <h2 ref={sectionHeadingRef} tabIndex={-1} style={{ fontSize: '18px', fontWeight: '600', color: '#111827', margin: 0, outline: 'none', scrollMarginTop: '12px' }}>{currentSection.title}</h2>
            {currentSection.description && (
              <p style={{ fontSize: '14px', color: '#6b7280', margin: '4px 0 0 0' }}>{currentSection.description}</p>
            )}
          </div>

          <div style={{ padding: '16px', display: 'flex', flexDirection: 'column', gap: '12px' }}>
            {currentSection.items.map((item, index) => {
              const answer = answers.get(item.id);
              const isAnswered = hasAnswer(answer?.value);
              
              // Determine pass/fail based on item type
              let isPassed = false;
              const itemFailed = isFailed(item, answer?.value);
              
              // Handle both legacy (min_value/max_value) and new (minValue/maxValue) formats
              const minVal = item.minValue ?? item.min_value;
              const maxVal = item.maxValue ?? item.max_value;
              
              if (item.type === "yes_no") {
                isPassed = answer?.value === true;
              } else if (item.type === "numeric" && isAnswered) {
                const numVal = Number(answer?.value);
                if (minVal !== undefined && maxVal !== undefined) {
                  isPassed = numVal >= minVal && numVal <= maxVal;
                } else {
                  isPassed = true; // No range = any value is OK
                }
              } else if (item.type === "text" && isAnswered) {
                isPassed = true; // Text entered = complete
              }

              return (
                <div
                  key={item.id}
                  id={`checklist-item-${item.id}`}
                  tabIndex={-1}
                  style={{
                    padding: '16px',
                    borderRadius: '12px',
                    border: `2px solid ${itemFailed ? '#fecaca' : isPassed ? '#bbf7d0' : '#e2e8f0'}`,
                    background: itemFailed ? '#fef2f2' : isPassed ? '#f0fdf4' : 'white',
                  }}
                >
                  <div style={{ display: 'flex', alignItems: 'flex-start', gap: '12px' }}>
                    <span style={{ 
                      width: '28px', 
                      height: '28px', 
                      borderRadius: '50%', 
                      background: isPassed ? '#22c55e' : itemFailed ? '#ef4444' : '#e2e8f0',
                      color: isPassed || itemFailed ? 'white' : '#6b7280',
                      display: 'flex', 
                      alignItems: 'center', 
                      justifyContent: 'center',
                      fontSize: '14px',
                      fontWeight: '600',
                      flexShrink: 0,
                    }}>
                      {isPassed ? '✓' : itemFailed ? '✗' : index + 1}
                    </span>

                    <div style={{ flex: 1 }}>
                      <div style={{ display: 'flex', alignItems: 'flex-start', justifyContent: 'space-between', gap: '12px', marginBottom: '8px' }}>
                        <div>
                          <p style={{ fontWeight: '500', color: '#111827', margin: 0, fontSize: '15px' }}>
                            {item.label || item.question}
                            {item.critical && (
                              <span style={{ marginLeft: '8px', fontSize: '11px', padding: '2px 8px', borderRadius: '9999px', background: '#fef3c7', color: '#92400e', fontWeight: '600' }}>CRITICAL</span>
                            )}
                            {item.photoRequired && (
                              <span style={{ marginLeft: '8px', fontSize: '11px', padding: '2px 8px', borderRadius: '9999px', background: '#dbeafe', color: '#1e40af', fontWeight: '600' }}>📷 PHOTO REQUIRED</span>
                            )}
                          </p>
                          {(item.hint || item.guidance) && (
                            <p style={{ fontSize: '13px', color: '#6b7280', margin: '4px 0 0 0' }}>{item.hint || item.guidance}</p>
                          )}
                        </div>
                      </div>

                      {/* Reference Image - "It should look like this" */}
                      {(item.referenceImageUrl || item.reference_image_url) && (
                        <div style={{ marginBottom: '12px', padding: '12px', background: '#eff6ff', borderRadius: '8px', border: '1px solid #bfdbfe' }}>
                          <div style={{ display: 'flex', alignItems: 'center', gap: '8px', marginBottom: '8px' }}>
                            <svg style={{ width: '16px', height: '16px', color: '#0057A8' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                              <path strokeLinecap="round" strokeLinejoin="round" d="M9 12l2 2 4-4m6 2a9 9 0 11-18 0 9 9 0 0118 0z" />
                            </svg>
                            <span style={{ fontSize: '13px', fontWeight: '600', color: '#0057A8' }}>
                              Reference: It should look like this
                            </span>
                          </div>
                          <img
                            src={item.referenceImageUrl || item.reference_image_url}
                            alt="Reference"
                            style={{
                              width: '100%',
                              maxWidth: '300px',
                              height: 'auto',
                              borderRadius: '6px',
                              border: '1px solid #bfdbfe',
                            }}
                          />
                        </div>
                      )}

                      {/* Answer Input - varies by type */}
                      {item.type === "yes_no" && (
                        <div style={{ display: 'flex', alignItems: 'center', gap: '8px', flexWrap: 'wrap' }}>
                          <button
                            onClick={() => handleAnswer(currentSection.id, item.id, true)}
                            disabled={isSaving}
                            style={{
                              flex: 1,
                              minWidth: '120px',
                              padding: '12px',
                              borderRadius: '8px',
                              border: isPassed ? '2px solid #22c55e' : '1px solid #e2e8f0',
                              background: isPassed ? '#dcfce7' : 'white',
                              color: isPassed ? '#166534' : '#374151',
                              fontWeight: '600',
                              fontSize: '14px',
                              cursor: 'pointer',
                              display: 'flex',
                              alignItems: 'center',
                              justifyContent: 'center',
                              gap: '6px',
                            }}
                          >
                            <svg style={{ width: '18px', height: '18px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                              <path strokeLinecap="round" strokeLinejoin="round" d="M5 13l4 4L19 7" />
                            </svg>
                            YES
                          </button>
                          <button
                            onClick={() => handleAnswer(currentSection.id, item.id, false)}
                            disabled={isSaving}
                            style={{
                              flex: 1,
                              minWidth: '120px',
                              padding: '12px',
                              borderRadius: '8px',
                              border: itemFailed ? '2px solid #ef4444' : '1px solid #e2e8f0',
                              background: itemFailed ? '#fee2e2' : 'white',
                              color: itemFailed ? '#991b1b' : '#374151',
                              fontWeight: '600',
                              fontSize: '14px',
                              cursor: 'pointer',
                              display: 'flex',
                              alignItems: 'center',
                              justifyContent: 'center',
                              gap: '6px',
                            }}
                          >
                            <svg style={{ width: '18px', height: '18px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                              <path strokeLinecap="round" strokeLinejoin="round" d="M6 18L18 6M6 6l12 12" />
                            </svg>
                            NO
                          </button>
                          {answer && (
                            <>
                              <button
                                onClick={() => handleAddComment(currentSection.id, item.id)}
                                style={{
                                  padding: '12px',
                                  borderRadius: '8px',
                                  border: '1px solid #e2e8f0',
                                  background: answer.comment ? '#fef3c7' : 'white',
                                  color: '#374151',
                                  cursor: 'pointer',
                                }}
                                title="Add comment"
                              >
                                <svg style={{ width: '18px', height: '18px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                                  <path strokeLinecap="round" strokeLinejoin="round" d="M7 8h10M7 12h4m1 8l-4-4H5a2 2 0 01-2-2V6a2 2 0 012-2h14a2 2 0 012 2v8a2 2 0 01-2 2h-3l-4 4z" />
                                </svg>
                              </button>
                              <button
                                onClick={() => handleAddPhoto(currentSection.id, item.id)}
                                style={{
                                  padding: '12px',
                                  borderRadius: '8px',
                                  border: '1px solid #e2e8f0',
                                  background: answer.photo_url ? '#dcfce7' : 'white',
                                  color: '#374151',
                                  cursor: 'pointer',
                                }}
                                title="Upload photo"
                              >
                                <svg style={{ width: '18px', height: '18px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                                  <path strokeLinecap="round" strokeLinejoin="round" d="M3 9a2 2 0 012-2h.93a2 2 0 001.664-.89l.812-1.22A2 2 0 0110.07 4h3.86a2 2 0 011.664.89l.812 1.22A2 2 0 0018.07 7H19a2 2 0 012 2v9a2 2 0 01-2 2H5a2 2 0 01-2-2V9z" />
                                  <path strokeLinecap="round" strokeLinejoin="round" d="M15 13a3 3 0 11-6 0 3 3 0 016 0z" />
                                </svg>
                              </button>
                              <button
                                onClick={() => handleRaiseConcern(item.id, item.label || item.question || '')}
                                style={{
                                  padding: '12px',
                                  borderRadius: '8px',
                                  border: '1px solid #fca5a5',
                                  background: '#fef2f2',
                                  color: '#dc2626',
                                  cursor: 'pointer',
                                }}
                                title="Raise concern"
                              >
                                <svg style={{ width: '18px', height: '18px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                                  <path strokeLinecap="round" strokeLinejoin="round" d="M12 9v2m0 4h.01m-6.938 4h13.856c1.54 0 2.502-1.667 1.732-3L13.732 4c-.77-1.333-2.694-1.333-3.464 0L3.34 16c-.77 1.333.192 3 1.732 3z" />
                                </svg>
                              </button>
                            </>
                          )}
                        </div>
                      )}

                      {item.type === "numeric" && (
                        <div style={{ display: 'flex', alignItems: 'center', gap: '8px', flexWrap: 'wrap' }}>
                          <div style={{ flex: 1, display: 'flex', alignItems: 'center', gap: '8px', minWidth: '200px' }}>
                            <input
                              type="number"
                              inputMode="decimal"
                              aria-label={item.label || item.question || "Numeric answer"}
                              placeholder={minVal !== undefined && maxVal !== undefined 
                                ? `${minVal} - ${maxVal}` 
                                : "Enter value"}
                              value={getInputValue(item.id)}
                              onChange={(e) => handleInputChangeWithAutosave(currentSection.id, item.id, "numeric", e.target.value)}
                              onBlur={(e) => commitInputDraft(currentSection.id, item.id, "numeric", e.currentTarget.value)}
                              onKeyDown={(e) => {
                                if (e.key === "Enter") {
                                  commitInputDraft(currentSection.id, item.id, "numeric", e.currentTarget.value);
                                  (e.target as HTMLInputElement).blur();
                                }
                              }}
                              style={{
                                flex: 1,
                                padding: '12px',
                                borderRadius: '8px',
                                border: answer ? '2px solid #22c55e' : '1px solid #e2e8f0',
                                fontSize: '16px',
                                fontWeight: '500',
                              }}
                            />
                            {item.unit && (
                              <span style={{ fontSize: '14px', color: '#6b7280', fontWeight: '500' }}>{item.unit}</span>
                            )}
                          </div>
                          {minVal !== undefined && maxVal !== undefined && (
                            <span style={{ fontSize: '12px', color: '#6b7280', whiteSpace: 'nowrap' }}>
                              Range: {minVal} - {maxVal}
                            </span>
                          )}
                          {answer && (
                            <>
                              <button
                                onClick={() => handleAddComment(currentSection.id, item.id)}
                                style={{
                                  padding: '12px',
                                  borderRadius: '8px',
                                  border: '1px solid #e2e8f0',
                                  background: answer.comment ? '#fef3c7' : 'white',
                                  color: '#374151',
                                  cursor: 'pointer',
                                }}
                                title="Add comment"
                              >
                                <svg style={{ width: '18px', height: '18px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                                  <path strokeLinecap="round" strokeLinejoin="round" d="M7 8h10M7 12h4m1 8l-4-4H5a2 2 0 01-2-2V6a2 2 0 012-2h14a2 2 0 012 2v8a2 2 0 01-2 2h-3l-4 4z" />
                                </svg>
                              </button>
                              <button
                                onClick={() => handleAddPhoto(currentSection.id, item.id)}
                                style={{
                                  padding: '12px',
                                  borderRadius: '8px',
                                  border: '1px solid #e2e8f0',
                                  background: answer.photo_url ? '#dcfce7' : 'white',
                                  color: '#374151',
                                  cursor: 'pointer',
                                }}
                                title="Upload photo"
                              >
                                <svg style={{ width: '18px', height: '18px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                                  <path strokeLinecap="round" strokeLinejoin="round" d="M3 9a2 2 0 012-2h.93a2 2 0 001.664-.89l.812-1.22A2 2 0 0110.07 4h3.86a2 2 0 011.664.89l.812 1.22A2 2 0 0018.07 7H19a2 2 0 012 2v9a2 2 0 01-2 2H5a2 2 0 01-2-2V9z" />
                                  <path strokeLinecap="round" strokeLinejoin="round" d="M15 13a3 3 0 11-6 0 3 3 0 016 0z" />
                                </svg>
                              </button>
                              <button
                                onClick={() => handleRaiseConcern(item.id, item.label || item.question || '')}
                                style={{
                                  padding: '12px',
                                  borderRadius: '8px',
                                  border: '1px solid #fca5a5',
                                  background: '#fef2f2',
                                  color: '#dc2626',
                                  cursor: 'pointer',
                                }}
                                title="Raise concern"
                              >
                                <svg style={{ width: '18px', height: '18px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                                  <path strokeLinecap="round" strokeLinejoin="round" d="M12 9v2m0 4h.01m-6.938 4h13.856c1.54 0 2.502-1.667 1.732-3L13.732 4c-.77-1.333-2.694-1.333-3.464 0L3.34 16c-.77 1.333.192 3 1.732 3z" />
                                </svg>
                              </button>
                            </>
                          )}
                        </div>
                      )}

                      {item.type === "text" && (
                        <div style={{ display: 'flex', alignItems: 'center', gap: '8px', flexWrap: 'wrap' }}>
                          <input
                            type="text"
                            aria-label={item.label || item.question || "Text answer"}
                            placeholder="Enter response..."
                            value={getInputValue(item.id)}
                              onChange={(e) => handleInputChangeWithAutosave(currentSection.id, item.id, "text", e.target.value)}
                              onBlur={(e) => commitInputDraft(currentSection.id, item.id, "text", e.currentTarget.value)}
                            onKeyDown={(e) => {
                              if (e.key === "Enter") {
                                commitInputDraft(currentSection.id, item.id, "text", e.currentTarget.value);
                                (e.target as HTMLInputElement).blur();
                              }
                            }}
                            style={{
                              flex: 1,
                              minWidth: '200px',
                              padding: '12px',
                              borderRadius: '8px',
                              border: answer ? '2px solid #22c55e' : '1px solid #e2e8f0',
                              fontSize: '16px',
                            }}
                          />
                          {answer && (
                            <>
                              <button
                                onClick={() => handleAddComment(currentSection.id, item.id)}
                                style={{
                                  padding: '12px',
                                  borderRadius: '8px',
                                  border: '1px solid #e2e8f0',
                                  background: answer.comment ? '#fef3c7' : 'white',
                                  color: '#374151',
                                  cursor: 'pointer',
                                }}
                                title="Add comment"
                              >
                                <svg style={{ width: '18px', height: '18px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                                  <path strokeLinecap="round" strokeLinejoin="round" d="M7 8h10M7 12h4m1 8l-4-4H5a2 2 0 01-2-2V6a2 2 0 012-2h14a2 2 0 012 2v8a2 2 0 01-2 2h-3l-4 4z" />
                                </svg>
                              </button>
                              <button
                                onClick={() => handleAddPhoto(currentSection.id, item.id)}
                                style={{
                                  padding: '12px',
                                  borderRadius: '8px',
                                  border: '1px solid #e2e8f0',
                                  background: answer.photo_url ? '#dcfce7' : 'white',
                                  color: '#374151',
                                  cursor: 'pointer',
                                }}
                                title="Upload photo"
                              >
                                <svg style={{ width: '18px', height: '18px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                                  <path strokeLinecap="round" strokeLinejoin="round" d="M3 9a2 2 0 012-2h.93a2 2 0 001.664-.89l.812-1.22A2 2 0 0110.07 4h3.86a2 2 0 011.664.89l.812 1.22A2 2 0 0018.07 7H19a2 2 0 012 2v9a2 2 0 01-2 2H5a2 2 0 01-2-2V9z" />
                                  <path strokeLinecap="round" strokeLinejoin="round" d="M15 13a3 3 0 11-6 0 3 3 0 016 0z" />
                                </svg>
                              </button>
                              <button
                                onClick={() => handleRaiseConcern(item.id, item.label || item.question || '')}
                                style={{
                                  padding: '12px',
                                  borderRadius: '8px',
                                  border: '1px solid #fca5a5',
                                  background: '#fef2f2',
                                  color: '#dc2626',
                                  cursor: 'pointer',
                                }}
                                title="Raise concern"
                              >
                                <svg style={{ width: '18px', height: '18px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                                  <path strokeLinecap="round" strokeLinejoin="round" d="M12 9v2m0 4h.01m-6.938 4h13.856c1.54 0 2.502-1.667 1.732-3L13.732 4c-.77-1.333-2.694-1.333-3.464 0L3.34 16c-.77 1.333.192 3 1.732 3z" />
                                </svg>
                              </button>
                            </>
                          )}
                        </div>
                      )}

                      {failureCommentsEnabled && itemFailed && (
                        <div style={{ marginTop: '12px' }}>
                          <Textarea
                            id={`failure-comment-${item.id}`}
                            label="What is wrong? (required)"
                            value={answer?.comment ?? ""}
                            onChange={(event) => saveAnswer(currentSection.id, item.id, { comment: event.target.value }, 400)}
                            onBlur={() => saves.current?.flush(item.id)}
                            error={!hasValidFailureComment(answer?.comment) ? "Enter at least 3 non-whitespace characters." : undefined}
                            onFocus={(event) => event.currentTarget.scrollIntoView({ block: "nearest" })}
                            style={{ fontSize: '16px' }}
                          />
                          <Button
                            variant="outline"
                            onClick={() => handleRaiseConcern(item.id, item.label || item.question || '')}
                          >
                            Raise Concern
                          </Button>
                        </div>
                      )}
                      <div aria-live="polite">
                        {saveStates.get(item.id) === "saving" && <p>Saving...</p>}
                        {saveStates.get(item.id) === "saved" && !pendingInputs.has(item.id) && <p>Saved</p>}
                        {saveStates.get(item.id) === "error" && (
                          <Alert variant="danger" title="Answer not saved">
                            {saveErrors.get(item.id) ?? "Check your connection or entry."}{" "}
                            <Button variant="outline" onClick={() => {
                              if (item.type === "numeric" && inputDrafts.has(item.id)) {
                                commitInputDraft(currentSection.id, item.id, "numeric", inputDrafts.get(item.id));
                              }
                              if (!invalidInputsRef.current.has(item.id)) void saves.current?.retry(item.id);
                            }}>Retry</Button>
                          </Alert>
                        )}
                      </div>
                      {/* Show uploaded photo */}
                      {answer?.photo_url && (
                        <div style={{ marginTop: '12px', padding: '12px', background: '#f0fdf4', borderRadius: '8px', border: '1px solid #bbf7d0' }}>
                          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '8px' }}>
                            <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                              <svg style={{ width: '16px', height: '16px', color: '#22c55e' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                                <path strokeLinecap="round" strokeLinejoin="round" d="M3 9a2 2 0 012-2h.93a2 2 0 001.664-.89l.812-1.22A2 2 0 0110.07 4h3.86a2 2 0 011.664.89l.812 1.22A2 2 0 0018.07 7H19a2 2 0 012 2v9a2 2 0 01-2 2H5a2 2 0 01-2-2V9z" />
                                <path strokeLinecap="round" strokeLinejoin="round" d="M15 13a3 3 0 11-6 0 3 3 0 016 0z" />
                              </svg>
                              <span style={{ fontSize: '13px', fontWeight: '600', color: '#166534' }}>
                                Your Photo
                              </span>
                            </div>
                            <button
                              onClick={() => handleAddPhoto(currentSection.id, item.id)}
                              style={{
                                padding: '6px 12px',
                                background: 'white',
                                border: '1px solid #bbf7d0',
                                borderRadius: '6px',
                                color: '#166534',
                                fontSize: '12px',
                                fontWeight: '600',
                                cursor: 'pointer',
                                display: 'flex',
                                alignItems: 'center',
                                gap: '4px',
                              }}
                            >
                              <svg style={{ width: '14px', height: '14px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                                <path strokeLinecap="round" strokeLinejoin="round" d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15" />
                              </svg>
                              Change
                            </button>
                          </div>
                          <img
                            src={answer.photo_url}
                            alt="Uploaded"
                            style={{
                              width: '100%',
                              maxWidth: '300px',
                              height: 'auto',
                              borderRadius: '6px',
                              border: '1px solid #bbf7d0',
                              cursor: 'pointer',
                            }}
                            onClick={() => window.open(answer.photo_url!, '_blank')}
                          />
                        </div>
                      )}

                      {/* Warning for missing required photo */}
                      {item.photoRequired && !answer?.photo_url && (
                        <div style={{ marginTop: '12px', padding: '12px', background: '#fef2f2', borderRadius: '8px', border: '1px solid #fecaca' }}>
                          <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                            <svg style={{ width: '16px', height: '16px', color: '#dc2626' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                              <path strokeLinecap="round" strokeLinejoin="round" d="M12 9v2m0 4h.01m-6.938 4h13.856c1.54 0 2.502-1.667 1.732-3L13.732 4c-.77-1.333-2.694-1.333-3.464 0L3.34 16c-.77 1.333.192 3 1.732 3z" />
                            </svg>
                            <span style={{ fontSize: '13px', fontWeight: '500', color: '#dc2626' }}>
                              Photo required - Please upload a photo to continue
                            </span>
                          </div>
                        </div>
                      )}

                      {/* Show existing comment */}
                      {answer?.comment && commentingItemId !== item.id && (
                        <div style={{ marginTop: '8px', padding: '8px 12px', background: '#fffbeb', borderRadius: '6px', border: '1px solid #fef3c7' }}>
                          <p style={{ fontSize: '13px', color: '#92400e', margin: 0 }}>
                            <strong>Note:</strong> {answer.comment}
                          </p>
                        </div>
                      )}
                    </div>
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      )}

      {/* Comment Modal */}
      {commentingItemId && (
        <div style={{
          position: 'fixed',
          inset: 0,
          background: 'rgba(0,0,0,0.5)',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          zIndex: 50,
          padding: '20px',
        }}>
          <div style={{ ...cardStyle, width: '100%', maxWidth: '400px', padding: '24px' }}>
            <h3 style={{ fontSize: '18px', fontWeight: '600', color: '#111827', marginBottom: '16px' }}>Add Comment</h3>
            <textarea
              value={commentText}
              onChange={(e) => setCommentText(e.target.value)}
              placeholder="Enter your comment or observation..."
              style={{
                width: '100%',
                padding: '12px',
                border: '1px solid #e2e8f0',
                borderRadius: '8px',
                fontSize: '14px',
                minHeight: '120px',
                resize: 'vertical',
              }}
            />
            <div style={{ display: 'flex', gap: '12px', marginTop: '16px' }}>
              <button
                onClick={() => { setCommentingItemId(null); setCommentText(""); }}
                style={{
                  flex: 1,
                  padding: '12px',
                  border: '1px solid #e2e8f0',
                  borderRadius: '8px',
                  background: 'white',
                  color: '#374151',
                  fontWeight: '500',
                  cursor: 'pointer',
                }}
              >
                Cancel
              </button>
              <button
                onClick={handleSaveComment}
                style={{
                  flex: 1,
                  padding: '12px',
                  border: 'none',
                  borderRadius: '8px',
                  background: BRAND_BLUE,
                  color: 'white',
                  fontWeight: '500',
                  cursor: 'pointer',
                }}
              >
                Save Comment
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Photo Capture Modal */}
      {uploadingItemId && (
        <div style={{
          position: 'fixed',
          inset: 0,
          background: 'rgba(0,0,0,0.85)',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          zIndex: 50,
          padding: '16px',
        }}>
          <div style={{ 
            width: '100%', 
            maxWidth: '500px', 
            background: 'white',
            borderRadius: '20px',
            overflow: 'hidden',
          }}>
            {/* Modal Header */}
            <div style={{ 
              padding: '16px 20px', 
              borderBottom: '1px solid #e2e8f0',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
            }}>
              <div>
                <h3 style={{ fontSize: '18px', fontWeight: '600', color: '#111827', margin: 0 }}>
                  📷 Capture Photo
                </h3>
                <p style={{ fontSize: '13px', color: '#6b7280', margin: '4px 0 0 0' }}>
                  Take a photo showing the current state
                </p>
              </div>
              <button
                onClick={() => { photoSession.current.cancel(); setUploadingItemId(null); setUploadingSectionId(null); }}
                style={{
                  width: '36px',
                  height: '36px',
                  border: 'none',
                  background: '#f1f5f9',
                  borderRadius: '50%',
                  color: '#64748b',
                  cursor: 'pointer',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                }}
              >
                <svg style={{ width: '20px', height: '20px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                  <path strokeLinecap="round" strokeLinejoin="round" d="M6 18L18 6M6 6l12 12" />
                </svg>
              </button>
            </div>
            
            {/* Camera Component */}
            <div style={{ padding: '20px' }}>
              <CameraCapture
                onCapture={(url) => {
                  if (!photoSession.current.isCurrent(photoSessionId)) return;
                  handlePhotoUpload(uploadingItemId, url);
                  if (url) {
                    photoSession.current.cancel();
                    setUploadingItemId(null);
                    setUploadingSectionId(null);
                  }
                }}
                currentImageUrl={answers.get(uploadingItemId)?.photo_url}
                bucket="checklist-images"
                path={`runs/${run?.id}`}
              />
            </div>
          </div>
        </div>
      )}

      {/* Raise Concern Modal */}
      {concernItemId && (
        <div style={{
          position: 'fixed',
          inset: 0,
          background: 'rgba(0,0,0,0.5)',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          zIndex: 50,
          padding: '20px',
        }}>
          <div style={{ ...cardStyle, width: '100%', maxWidth: '480px', padding: '24px', maxHeight: '90vh', overflowY: 'auto' }}>
            {/* Header */}
            <div style={{ display: 'flex', alignItems: 'center', gap: '12px', marginBottom: '20px' }}>
              <div style={{
                width: '44px',
                height: '44px',
                borderRadius: '12px',
                background: '#fef2f2',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
              }}>
                <svg style={{ width: '24px', height: '24px', color: '#dc2626' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                  <path strokeLinecap="round" strokeLinejoin="round" d="M12 9v2m0 4h.01m-6.938 4h13.856c1.54 0 2.502-1.667 1.732-3L13.732 4c-.77-1.333-2.694-1.333-3.464 0L3.34 16c-.77 1.333.192 3 1.732 3z" />
                </svg>
              </div>
              <div>
                <h3 style={{ fontSize: '18px', fontWeight: '600', color: '#111827', margin: 0 }}>Raise a Concern</h3>
                <p style={{ fontSize: '13px', color: '#6b7280', margin: '4px 0 0 0' }}>
                  Re: {concernItemLabel}
                </p>
              </div>
            </div>

            {/* Severity Selection */}
            <div style={{ marginBottom: '16px' }}>
              <label style={{ display: 'block', fontSize: '14px', fontWeight: '600', color: '#374151', marginBottom: '8px' }}>
                Severity Level
              </label>
              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, 1fr)', gap: '8px' }}>
                {[
                  { value: 'low', label: 'Low', color: '#22c55e', bg: '#dcfce7' },
                  { value: 'medium', label: 'Medium', color: '#f59e0b', bg: '#fef3c7' },
                  { value: 'high', label: 'High', color: '#f97316', bg: '#ffedd5' },
                  { value: 'critical', label: 'Critical', color: '#dc2626', bg: '#fef2f2' },
                ].map((option) => (
                  <button
                    key={option.value}
                    onClick={() => setConcernSeverity(option.value as typeof concernSeverity)}
                    style={{
                      padding: '10px 8px',
                      borderRadius: '8px',
                      border: concernSeverity === option.value ? `2px solid ${option.color}` : '1px solid #e2e8f0',
                      background: concernSeverity === option.value ? option.bg : 'white',
                      color: concernSeverity === option.value ? option.color : '#6b7280',
                      fontWeight: '600',
                      fontSize: '12px',
                      cursor: 'pointer',
                    }}
                  >
                    {option.label}
                  </button>
                ))}
              </div>
            </div>

            {/* Description */}
            <div style={{ marginBottom: '16px' }}>
              <label style={{ display: 'block', fontSize: '14px', fontWeight: '600', color: '#374151', marginBottom: '8px' }}>
                What&apos;s the issue? *
              </label>
              <textarea
                value={concernDescription}
                onChange={(e) => setConcernDescription(e.target.value)}
                placeholder="Describe what you've observed..."
                style={{
                  width: '100%',
                  padding: '12px',
                  border: '2px solid #e2e8f0',
                  borderRadius: '8px',
                  fontSize: '14px',
                  minHeight: '100px',
                  resize: 'vertical',
                }}
              />
            </div>

            {/* Photo (Optional) */}
            <div style={{ marginBottom: '20px' }}>
              <label style={{ display: 'block', fontSize: '14px', fontWeight: '600', color: '#374151', marginBottom: '8px' }}>
                Add Photo (Optional)
              </label>
              {!showConcernCamera && !concernPhotoUrl && (
                <button
                  onClick={() => setShowConcernCamera(true)}
                  style={{
                    width: '100%',
                    padding: '16px',
                    borderRadius: '8px',
                    border: '2px dashed #e2e8f0',
                    background: '#f8fafc',
                    color: '#64748b',
                    fontWeight: '500',
                    fontSize: '14px',
                    cursor: 'pointer',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                    gap: '8px',
                  }}
                >
                  <svg style={{ width: '20px', height: '20px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                    <path strokeLinecap="round" strokeLinejoin="round" d="M3 9a2 2 0 012-2h.93a2 2 0 001.664-.89l.812-1.22A2 2 0 0110.07 4h3.86a2 2 0 011.664.89l.812 1.22A2 2 0 0018.07 7H19a2 2 0 012 2v9a2 2 0 01-2 2H5a2 2 0 01-2-2V9z" />
                    <path strokeLinecap="round" strokeLinejoin="round" d="M15 13a3 3 0 11-6 0 3 3 0 016 0z" />
                  </svg>
                  Take Photo
                </button>
              )}
              {showConcernCamera && (
                <div style={{ borderRadius: '8px', overflow: 'hidden' }}>
                  <CameraCapture
                    onCapture={handleConcernPhotoCapture}
                    bucket="checklist-images"
                    path={`concerns/${machine?.id}`}
                  />
                </div>
              )}
              {concernPhotoUrl && !showConcernCamera && (
                <div style={{ position: 'relative' }}>
                  <img
                    src={concernPhotoUrl}
                    alt="Concern"
                    style={{ width: '100%', maxHeight: '200px', objectFit: 'cover', borderRadius: '8px' }}
                  />
                  <button
                    onClick={() => { setConcernPhotoUrl(null); }}
                    style={{
                      position: 'absolute',
                      top: '8px',
                      right: '8px',
                      width: '32px',
                      height: '32px',
                      borderRadius: '50%',
                      background: 'rgba(0,0,0,0.6)',
                      border: 'none',
                      color: 'white',
                      cursor: 'pointer',
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                    }}
                  >
                    <svg style={{ width: '16px', height: '16px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                      <path strokeLinecap="round" strokeLinejoin="round" d="M6 18L18 6M6 6l12 12" />
                    </svg>
                  </button>
                </div>
              )}
            </div>

            {/* Actions */}
            <div style={{ display: 'flex', gap: '12px' }}>
              <button
                onClick={() => {
                  setConcernItemId(null);
                  setConcernItemLabel('');
                  setConcernDescription('');
                  setConcernPhotoUrl(null);
                  setShowConcernCamera(false);
                }}
                style={{
                  flex: 1,
                  padding: '14px',
                  border: '1px solid #e2e8f0',
                  borderRadius: '10px',
                  background: 'white',
                  color: '#374151',
                  fontWeight: '600',
                  fontSize: '14px',
                  cursor: 'pointer',
                }}
              >
                Cancel
              </button>
              <button
                onClick={handleSubmitConcern}
                disabled={!concernDescription.trim() || isSubmittingConcern}
                style={{
                  flex: 1,
                  padding: '14px',
                  border: 'none',
                  borderRadius: '10px',
                  background: concernDescription.trim() ? '#dc2626' : '#fca5a5',
                  color: 'white',
                  fontWeight: '600',
                  fontSize: '14px',
                  cursor: concernDescription.trim() ? 'pointer' : 'not-allowed',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  gap: '8px',
                }}
              >
                {isSubmittingConcern ? 'Submitting...' : (
                  <>
                    <svg style={{ width: '18px', height: '18px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                      <path strokeLinecap="round" strokeLinejoin="round" d="M12 9v2m0 4h.01m-6.938 4h13.856c1.54 0 2.502-1.667 1.732-3L13.732 4c-.77-1.333-2.694-1.333-3.464 0L3.34 16c-.77 1.333.192 3 1.732 3z" />
                    </svg>
                    Submit Concern
                  </>
                )}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Remaining Items Warning */}
      {!allItemsAnswered && (
        <div style={{ ...cardStyle, padding: '16px', marginBottom: '16px', background: '#fffbeb', borderColor: '#fef3c7' }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: '8px', marginBottom: '12px' }}>
            <svg style={{ width: '20px', height: '20px', color: '#d97706' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
              <path strokeLinecap="round" strokeLinejoin="round" d="M12 9v2m0 4h.01m-6.938 4h13.856c1.54 0 2.502-1.667 1.732-3L13.732 4c-.77-1.333-2.694-1.333-3.464 0L3.34 16c-.77 1.333.192 3 1.732 3z" />
            </svg>
            <span style={{ fontWeight: '600', color: '#92400e' }}>
              {totalItems - answeredCount > 0 && `${totalItems - answeredCount} item${totalItems - answeredCount !== 1 ? 's' : ''} remaining`}
              {totalItems - answeredCount > 0 && missingPhotos > 0 && ' • '}
              {missingPhotos > 0 && `${missingPhotos} photo${missingPhotos !== 1 ? 's' : ''} required`}
            </span>
          </div>
          <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
            {sections.map((section) => {
              const unansweredItems = section.items.filter(item => !hasAnswer(answers.get(item.id)?.value));
              const missingPhotoItems = section.items.filter(item => item.photoRequired && (!answers.get(item.id) || !answers.get(item.id)?.photo_url));
              const missingComments = failureCommentsEnabled ? section.items.filter(item => isFailed(item, answers.get(item.id)?.value) && !hasValidFailureComment(answers.get(item.id)?.comment)) : [];
              const attentionItems = section.items.filter((item) =>
                unansweredItems.includes(item) || missingPhotoItems.includes(item) || missingComments.includes(item));
              if (attentionItems.length === 0) return null;
              return (
                <div key={section.id}>
                  <button
                    onClick={() => setCurrentSectionIndex(sections.indexOf(section))}
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      gap: '8px',
                      padding: '8px 12px',
                      minHeight: '44px',
                      background: 'white',
                      border: '1px solid #e2e8f0',
                      borderRadius: '6px',
                      cursor: 'pointer',
                      width: '100%',
                      textAlign: 'left',
                    }}
                  >
                    <span style={{ fontSize: '14px', fontWeight: '500', color: '#374151' }}>
                      {section.title}
                    </span>
                    <span style={{ fontSize: '12px', color: '#6b7280' }}>
                      {unansweredItems.length > 0 && `(${unansweredItems.length} unanswered`}
                      {unansweredItems.length > 0 && missingPhotoItems.length > 0 && ', '}
                      {missingPhotoItems.length > 0 && `${missingPhotoItems.length} photo${missingPhotoItems.length !== 1 ? 's' : ''}`}
                      {missingComments.length > 0 && ` ${missingComments.length} failure comment${missingComments.length === 1 ? '' : 's'} needed`}
                      {(unansweredItems.length > 0 || missingPhotoItems.length > 0) && ')'}
                    </span>
                    <svg style={{ width: '16px', height: '16px', color: '#9ca3af', marginLeft: 'auto' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                      <path strokeLinecap="round" strokeLinejoin="round" d="M9 5l7 7-7 7" />
                    </svg>
                  </button>
                  {attentionItems.map((item) => (
                    <button
                      key={item.id}
                      type="button"
                      onClick={() => {
                        setCurrentSectionIndex(sections.indexOf(section));
                        requestAnimationFrame(() => {
                          const target = document.getElementById(`checklist-item-${item.id}`);
                          target?.scrollIntoView({ block: "center" });
                          target?.focus();
                        });
                      }}
                      style={{
                        margin: "6px 0 0 18px", padding: "4px 8px", minHeight: "44px", border: 0,
                        background: "transparent", color: BRAND_BLUE, textAlign: "left",
                        textDecoration: "underline", cursor: "pointer",
                      }}
                    >
                      Go to {item.label || item.question || "checklist item"}
                      {missingComments.includes(item) ? " — failure comment needed" :
                        missingPhotoItems.includes(item) ? " — photo required" : " — unanswered"}
                    </button>
                  ))}
                </div>
              );
            })}
          </div>
        </div>
      )}

      {/* Navigation and Complete */}
      <div style={{ display: 'flex', gap: '12px', marginBottom: '24px' }}>
        <button
          onClick={() => goToSection(Math.max(0, currentSectionIndex - 1))}
          disabled={currentSectionIndex === 0}
          style={{
            padding: '12px 20px',
            border: '1px solid #e2e8f0',
            borderRadius: '8px',
            background: 'white',
            color: currentSectionIndex === 0 ? '#94a3b8' : '#374151',
            fontWeight: '500',
            cursor: currentSectionIndex === 0 ? 'not-allowed' : 'pointer',
          }}
        >
          ← Previous
        </button>

        {currentSectionIndex < sections.length - 1 ? (
          <button
            onClick={() => goToSection(currentSectionIndex + 1)}
            style={{
              flex: 1,
              padding: '12px 20px',
              border: 'none',
              borderRadius: '8px',
              background: BRAND_BLUE,
              color: 'white',
              fontWeight: '500',
              cursor: 'pointer',
            }}
          >
            Next Section →
          </button>
        ) : (
          <button
            onClick={handleComplete}
            disabled={!allItemsAnswered || isCompleting}
            style={{
              flex: 1,
              padding: '12px 20px',
              border: 'none',
              borderRadius: '8px',
              background: allItemsAnswered ? '#22c55e' : '#94a3b8',
              color: 'white',
              fontWeight: '600',
              cursor: allItemsAnswered ? 'pointer' : 'not-allowed',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              gap: '8px',
            }}
          >
            {isCompleting ? 'Completing...' : (
              <>
                <svg style={{ width: '20px', height: '20px' }} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
                  <path strokeLinecap="round" strokeLinejoin="round" d="M9 12l2 2 4-4m6 2a9 9 0 11-18 0 9 9 0 0118 0z" />
                </svg>
                Complete Checklist
              </>
            )}
          </button>
        )}
      </div>
      </section>
      </div>

      {/* Abort Option */}
      <div style={{ textAlign: 'center' }}>
        <button
          onClick={handleAbort}
          style={{
            padding: '8px 16px',
            border: 'none',
            background: 'transparent',
            color: '#dc2626',
            fontSize: '14px',
            cursor: 'pointer',
          }}
        >
          Abort Checklist
        </button>
      </div>
    </fieldset>
  );
}
