export const A2UI_BASIC_CATALOG_ID = "https://a2ui.org/specification/v1_0/catalogs/basic/catalog.json";
export const A2UI_VEGACHART_CATALOG_ID = "https://a2ui.org/specification/v1_0/catalogs/vegachart/catalog.json";
export const A2UI_AGENT_CHANGELOG_CATALOG_ID = "https://devcentr.org/a2ui/catalogs/agent-changelog/v1/catalog.json";

export interface JsonPointerRef {
  path: string;
}

export type DynamicValue<T = unknown> = T | JsonPointerRef;

export interface A2UIAction {
  name: string;
  label?: string;
  tone?: "default" | "primary" | "outline" | "quiet" | "destructive";
  context?: Record<string, unknown>;
}

export interface A2UIComponentDef {
  id: string;
  component: string;
  catalogId?: string;
  child?: string;
  children?: string[];
  weight?: number;
  [key: string]: unknown;
}

export interface CreateSurfacePayload {
  surfaceId: string;
  catalogId?: string;
  sendDataModel?: boolean;
  components?: A2UIComponentDef[];
  dataModel?: Record<string, unknown>;
  metadata?: Record<string, unknown>;
}

export interface UpdateComponentsPayload {
  surfaceId: string;
  components: A2UIComponentDef[];
}

export interface UpdateDataModelPayload {
  surfaceId: string;
  path?: string;
  op?: "add" | "replace" | "remove";
  value?: unknown;
}

export interface DeleteSurfacePayload {
  surfaceId: string;
}

export type A2UIMessage =
  | { version: "1.0"; createSurface: CreateSurfacePayload }
  | { version: "1.0"; updateComponents: UpdateComponentsPayload }
  | { version: "1.0"; updateDataModel: UpdateDataModelPayload }
  | { version: "1.0"; deleteSurface: DeleteSurfacePayload };

export interface A2UISurfaceState {
  surfaceId: string;
  catalogId: string;
  rootId: string;
  components: Record<string, A2UIComponentDef>;
  dataModel: Record<string, unknown>;
  metadata: Record<string, unknown>;
}

export interface A2UIActionEvent {
  surfaceId: string;
  componentId: string;
  action: A2UIAction;
  payload: Record<string, unknown>;
}

export interface VegaBarPoint {
  label: string;
  value: number;
  series?: string;
}
